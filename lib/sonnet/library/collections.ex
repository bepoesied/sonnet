defmodule Sonnet.Library.Collections do
  @moduledoc false

  import Ecto.Query, warn: false

  alias Ecto.Multi
  alias Sonnet.Library
  alias Sonnet.Library.Book
  alias Sonnet.Library.Books
  alias Sonnet.Library.Collection
  alias Sonnet.Library.CollectionItem
  alias Sonnet.Library.CollectionSummary
  alias Sonnet.Library.Progress
  alias Sonnet.Repo

  def list_all_collections_options do
    Repo.all(from c in Collection, order_by: [asc: fragment("lower(?)", c.name)])
  end

  def list_collections(user_id \\ nil) do
    collections = Repo.all(from c in Collection, order_by: [asc: fragment("lower(?)", c.name)])
    hydrate_collection_summaries(collections, user_id)
  end

  def collection_exists?(id) do
    Repo.exists?(from c in Collection, where: c.id == ^id)
  end

  def get_collection(id, user_id \\ nil) do
    case Repo.get(Collection, id) do
      nil -> nil
      collection -> hydrate_collection_detail(collection, user_id)
    end
  end

  def get_collection!(id, user_id \\ nil) do
    Repo.get!(Collection, id) |> hydrate_collection_detail(user_id)
  end

  def find_or_create_collection(name) when is_binary(name) do
    find_or_create_in_repo(Repo, name)
  end

  def create_collection(attrs) do
    %Collection{}
    |> Collection.changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, collection} ->
        Library.broadcast_books_updated()
        {:ok, collection}

      error ->
        error
    end
  end

  def update_collection(id, attrs) do
    collection = Repo.get!(Collection, id)
    old_cover_key = collection.cover_s3_key

    Multi.new()
    |> Multi.update(:collection, Collection.changeset(collection, attrs))
    |> Multi.merge(fn %{collection: updated_collection} ->
      Books.enqueue_cover_cleanup_if_changed(old_cover_key, updated_collection.cover_s3_key)
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{collection: updated_collection}} ->
        Library.broadcast_books_updated()
        {:ok, updated_collection}

      {:error, :collection, changeset, _changes} ->
        {:error, changeset}
    end
  end

  def delete_collection(id) do
    case Repo.get(Collection, id) do
      nil ->
        {:error, :not_found}

      collection ->
        multi =
          Multi.delete_all(
            Multi.new(),
            :delete_collection,
            from(c in Collection, where: c.id == ^id)
          )
          |> Books.maybe_enqueue_cover_cleanup(collection.cover_s3_key)

        case Repo.transaction(multi) do
          {:ok, %{delete_collection: {1, _}}} ->
            Library.broadcast_books_updated()
            {:ok, nil}

          {:ok, %{delete_collection: {0, _}}} ->
            {:error, :not_found}
        end
    end
  end

  def add_collection_to_collection(parent_collection_id, child_collection_id, opts \\ []) do
    if creates_cycle?(parent_collection_id, child_collection_id) do
      {:error, :cycle_detected}
    else
      position =
        Keyword.get_lazy(opts, :position, fn -> next_position(parent_collection_id) end)

      sequence = Keyword.get(opts, :sequence)

      %CollectionItem{}
      |> CollectionItem.changeset(%{
        collection_id: parent_collection_id,
        child_collection_id: child_collection_id,
        position: position,
        sequence: sequence
      })
      |> Repo.insert()
      |> case do
        {:ok, item} ->
          Library.broadcast_books_updated()
          {:ok, item}

        error ->
          error
      end
    end
  end

  def add_book_to_collection(collection_id, book_id, opts \\ []) do
    position = Keyword.get_lazy(opts, :position, fn -> next_position(collection_id) end)
    sequence = Keyword.get(opts, :sequence)

    %CollectionItem{}
    |> CollectionItem.changeset(%{
      collection_id: collection_id,
      book_id: book_id,
      position: position,
      sequence: sequence
    })
    |> Repo.insert()
    |> case do
      {:ok, item} ->
        Library.broadcast_books_updated()
        {:ok, item}

      error ->
        error
    end
  end

  @doc """
  Builds an `Ecto.Multi` that finds or creates a collection by `name`, ensures
  `book_id` is attached with the given `:sequence` / `:sort_order`, populates
  the collection description if it is currently blank, and re-indexes item
  positions in sequence order.
  """
  def put_book_in_series_multi(name, book_id, opts \\ []) when is_binary(name) do
    sequence = Keyword.get(opts, :sequence)
    sort_order = Keyword.get(opts, :sort_order)
    description = Keyword.get(opts, :description)

    Multi.new()
    |> Multi.run(:series_collection_found, fn repo, _ ->
      find_or_create_in_repo(repo, name)
    end)
    |> Multi.run(:series_collection, fn repo, %{series_collection_found: col} ->
      case repo.one(from c in Collection, where: c.id == ^col.id, lock: "FOR UPDATE") do
        nil ->
          {:error, :collection_not_found}

        %Collection{} = locked ->
          if blank?(locked.description) and not blank?(description) do
            locked
            |> Collection.changeset(%{description: description})
            |> repo.update()
          else
            {:ok, locked}
          end
      end
    end)
    |> Multi.run(:series_item_upserted, fn repo, %{series_collection: col} ->
      item_attrs =
        %{sequence: sequence}
        |> then(fn attrs ->
          if is_number(sort_order), do: Map.put(attrs, :sort_order, sort_order * 1.0), else: attrs
        end)

      case repo.get_by(CollectionItem, collection_id: col.id, book_id: book_id) do
        nil ->
          %CollectionItem{}
          |> CollectionItem.changeset(
            Map.merge(item_attrs, %{
              collection_id: col.id,
              book_id: book_id,
              position: next_position(col.id, repo)
            })
          )
          |> repo.insert()

        %CollectionItem{} = existing ->
          existing
          |> CollectionItem.changeset(item_attrs)
          |> repo.update()
      end
    end)
    |> Multi.run(:series_item, fn repo, %{series_collection: col, series_item_upserted: item} ->
      reindex_collection_by_sequence(repo, col.id)
      {:ok, repo.get!(CollectionItem, item.id)}
    end)
  end

  defp reindex_collection_by_sequence(repo, collection_id) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    repo.query!(
      """
      UPDATE collection_items AS ci
      SET position = ranked.new_pos, updated_at = $2
      FROM (
        SELECT id, (ROW_NUMBER() OVER (ORDER BY sort_order ASC NULLS LAST, position ASC, id ASC) - 1)::integer AS new_pos
        FROM collection_items
        WHERE collection_id = $1
      ) AS ranked
      WHERE ci.id = ranked.id
        AND ci.collection_id = $1
        AND ci.position IS DISTINCT FROM ranked.new_pos
      """,
      [collection_id, now]
    )
  end

  defp blank?(nil), do: true
  defp blank?(val) when is_binary(val), do: String.trim(val) == ""
  defp blank?(_), do: false

  def update_collection_item(item_id, attrs) do
    case Repo.get(CollectionItem, item_id) do
      nil ->
        {:error, :not_found}

      item ->
        item
        |> CollectionItem.changeset(attrs)
        |> Repo.update()
        |> case do
          {:ok, updated} ->
            Library.broadcast_books_updated()
            {:ok, updated}

          error ->
            error
        end
    end
  end

  def remove_collection_item(item_id) do
    case Repo.get(CollectionItem, item_id) do
      nil ->
        {:error, :not_found}

      item ->
        case Repo.delete(item) do
          {:ok, deleted} ->
            Library.broadcast_books_updated()
            {:ok, deleted}

          error ->
            error
        end
    end
  end

  def reorder_collection_items(collection_id, ordered_item_ids) when is_list(ordered_item_ids) do
    Repo.transaction(fn ->
      from(c in Collection, where: c.id == ^collection_id, lock: "FOR UPDATE")
      |> Repo.one()

      now = DateTime.utc_now() |> DateTime.truncate(:second)

      ordered_item_ids
      |> Enum.with_index()
      |> Enum.each(fn {item_id, pos} ->
        from(ci in CollectionItem,
          where: ci.id == ^item_id and ci.collection_id == ^collection_id
        )
        |> Repo.update_all(set: [position: pos, updated_at: now])
      end)

      :ok
    end)
    |> case do
      {:ok, :ok} ->
        Library.broadcast_books_updated()
        :ok

      error ->
        error
    end
  end

  def collection_breadcrumbs(collection_id, trail_ids \\ []) do
    explicit_ids =
      trail_ids
      |> Enum.filter(&is_integer/1)
      |> Enum.reject(&(&1 == collection_id))

    if explicit_ids != [] do
      by_id =
        from(c in Collection, where: c.id in ^explicit_ids)
        |> Repo.all()
        |> Map.new(&{&1.id, &1})

      explicit_ids
      |> Enum.map(&Map.get(by_id, &1))
      |> Enum.reject(&is_nil/1)
    else
      edges = all_collection_edges()
      walk_default_ancestors(collection_id, edges, MapSet.new([collection_id]), [])
    end
  end

  def ancestor_collection_ids(collection_id) do
    edges = all_collection_edges()
    collect_ancestors([collection_id], edges, MapSet.new([collection_id]))
  end

  def descendant_book_ids(collection_id) do
    all_items = all_collection_items_light()
    items_by_parent = Enum.group_by(all_items, & &1.collection_id)

    collect_descendant_books(collection_id, items_by_parent, MapSet.new())
    |> elem(0)
    |> Enum.uniq()
  end

  def all_collection_items_light do
    from(ci in CollectionItem,
      order_by: [asc: ci.position, asc_nulls_last: ci.sort_order, asc: ci.id],
      select: %{
        id: ci.id,
        collection_id: ci.collection_id,
        child_collection_id: ci.child_collection_id,
        book_id: ci.book_id,
        position: ci.position,
        sequence: ci.sequence,
        sort_order: ci.sort_order
      }
    )
    |> Repo.all()
  end

  def collect_descendant_books(col_id, items_by_parent, visited) do
    if MapSet.member?(visited, col_id) do
      {[], visited}
    else
      visited = MapSet.put(visited, col_id)
      items = Map.get(items_by_parent, col_id, [])

      Enum.reduce(items, {[], visited}, fn item, {acc_books, acc_visited} ->
        cond do
          not is_nil(item.book_id) ->
            {acc_books ++ [item.book_id], acc_visited}

          not is_nil(item.child_collection_id) ->
            {child_books, next_visited} =
              collect_descendant_books(item.child_collection_id, items_by_parent, acc_visited)

            {acc_books ++ child_books, next_visited}

          true ->
            {acc_books, acc_visited}
        end
      end)
    end
  end

  def book_location_labels([]), do: %{}

  def book_location_labels(book_ids) do
    ids = Enum.uniq(book_ids)

    memberships =
      from(ci in CollectionItem,
        join: c in Collection,
        on: c.id == ci.collection_id,
        where: ci.book_id in ^ids,
        order_by: [asc: fragment("lower(?)", c.name)],
        select: {ci.book_id, c.id, c.name, ci.sequence}
      )
      |> Repo.all()
      |> Enum.group_by(&elem(&1, 0))

    edges = all_collection_edges()

    col_names =
      from(c in Collection, select: {c.id, c.name})
      |> Repo.all()
      |> Map.new()

    Map.new(ids, fn bid ->
      label =
        case Map.get(memberships, bid, []) do
          [{_bid, cid, cname, seq} | _] ->
            chain = ancestor_name_chain(cid, edges, col_names, MapSet.new([cid]), [cname])
            {prefix, [last]} = Enum.split(chain, -1)
            tail = if is_binary(seq) and seq != "", do: "#{last} ##{seq}", else: last
            Enum.join(prefix ++ [tail], " › ")

          [] ->
            nil
        end

      {bid, label}
    end)
  end

  def attach_book_location_labels(books) do
    labels = book_location_labels(Enum.map(books, & &1.id))
    Enum.map(books, &%{&1 | location_label: Map.get(labels, &1.id)})
  end

  def find_or_create_in_repo(repo, raw_name) do
    name = String.trim(raw_name)
    lowered = String.downcase(name)

    case repo.one(from c in Collection, where: fragment("lower(?)", c.name) == ^lowered) do
      %Collection{} = existing ->
        {:ok, existing}

      nil ->
        case repo.insert(Collection.changeset(%Collection{}, %{name: name}),
               on_conflict: :nothing,
               conflict_target: {:unsafe_fragment, "(lower(name))"}
             ) do
          {:ok, %Collection{id: id} = col} when not is_nil(id) ->
            {:ok, col}

          {:ok, %Collection{id: nil}} ->
            case repo.one(from c in Collection, where: fragment("lower(?)", c.name) == ^lowered) do
              %Collection{} = existing -> {:ok, existing}
              nil -> {:error, :collection_creation_failed}
            end

          {:error, changeset} ->
            {:error, changeset}
        end
    end
  end

  def next_position(collection_id, repo \\ Repo) do
    max_pos =
      from(ci in CollectionItem,
        where: ci.collection_id == ^collection_id,
        select: max(ci.position)
      )
      |> repo.one()

    case max_pos do
      nil -> 0
      pos -> pos + 1
    end
  end

  defp all_collection_edges do
    from(ci in CollectionItem,
      where: not is_nil(ci.child_collection_id),
      select: {ci.collection_id, ci.child_collection_id}
    )
    |> Repo.all()
  end

  defp creates_cycle?(parent_id, child_id) when parent_id == child_id, do: true

  defp creates_cycle?(parent_id, child_id) do
    MapSet.member?(ancestor_collection_ids(parent_id), child_id)
  end

  defp collect_ancestors([], _edges, visited), do: visited

  defp collect_ancestors(frontier, edges, visited) do
    parents =
      for {p, c} <- edges,
          c in frontier,
          not MapSet.member?(visited, p),
          uniq: true,
          do: p

    collect_ancestors(parents, edges, Enum.reduce(parents, visited, &MapSet.put(&2, &1)))
  end

  defp walk_default_ancestors(col_id, edges, visited, acc) do
    case Enum.find(edges, fn {p, c} -> c == col_id and not MapSet.member?(visited, p) end) do
      {parent_id, _} ->
        case Repo.get(Collection, parent_id) do
          nil ->
            acc

          parent ->
            walk_default_ancestors(parent_id, edges, MapSet.put(visited, parent_id), [
              parent | acc
            ])
        end

      nil ->
        acc
    end
  end

  defp ancestor_name_chain(col_id, edges, col_names, visited, acc) do
    case Enum.find(edges, fn {p, c} -> c == col_id and not MapSet.member?(visited, p) end) do
      {parent_id, _} ->
        case Map.get(col_names, parent_id) do
          nil ->
            acc

          parent_name ->
            ancestor_name_chain(
              parent_id,
              edges,
              col_names,
              MapSet.put(visited, parent_id),
              [parent_name | acc]
            )
        end

      nil ->
        acc
    end
  end

  defp hydrate_collection_summaries([], _user_id), do: []

  defp hydrate_collection_summaries(collections, user_id) do
    all_items = all_collection_items_light()
    items_by_parent = Enum.group_by(all_items, & &1.collection_id)

    parents_by_child =
      all_items
      |> Enum.reject(&is_nil(&1.child_collection_id))
      |> Enum.group_by(& &1.child_collection_id, & &1.collection_id)
      |> Map.new(fn {child_id, parent_ids} ->
        {child_id, parent_ids |> Enum.uniq() |> Enum.sort()}
      end)

    all_col_covers =
      from(c in Collection, where: not is_nil(c.cover_s3_key), select: {c.id, c.cover_s3_key})
      |> Repo.all()
      |> Map.new()

    all_book_ids =
      all_items
      |> Enum.map(& &1.book_id)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    books_meta =
      if all_book_ids == [] do
        %{}
      else
        from(b in Book, where: b.id in ^all_book_ids, select: {b.id, {b.cover_s3_key, b.author}})
        |> Repo.all()
        |> Map.new()
      end

    activity_by_book = Progress.user_book_activity_map(user_id, all_book_ids)

    completed_book_ids =
      activity_by_book
      |> Enum.filter(fn {_bid, %{is_completed: completed?}} -> completed? end)
      |> MapSet.new(fn {bid, _} -> bid end)

    Enum.map(collections, fn collection ->
      direct_items = Map.get(items_by_parent, collection.id, [])
      parent_ids = Map.get(parents_by_child, collection.id, [])

      descendant_ids =
        collection.id
        |> collect_descendant_books(items_by_parent, MapSet.new())
        |> elem(0)
        |> Enum.uniq()

      completed_count = Enum.count(descendant_ids, &MapSet.member?(completed_book_ids, &1))
      total_count = length(descendant_ids)

      last_played_at =
        descendant_ids
        |> Enum.map(fn bid ->
          case Map.get(activity_by_book, bid) do
            %{updated_at: %DateTime{} = dt} -> dt
            _ -> nil
          end
        end)
        |> Enum.reject(&is_nil/1)
        |> Enum.max(DateTime, fn -> nil end)

      next_book_id =
        Enum.find(descendant_ids, &(not MapSet.member?(completed_book_ids, &1))) ||
          List.first(descendant_ids)

      direct_covers =
        direct_items
        |> Enum.map(fn item ->
          cond do
            not is_nil(item.book_id) ->
              books_meta |> Map.get(item.book_id, {nil, nil}) |> elem(0)

            not is_nil(item.child_collection_id) ->
              Map.get(all_col_covers, item.child_collection_id) ||
                item.child_collection_id
                |> collect_descendant_books(items_by_parent, MapSet.new())
                |> elem(0)
                |> Enum.find_value(fn bid ->
                  books_meta |> Map.get(bid, {nil, nil}) |> elem(0)
                end)

            true ->
              nil
          end
        end)
        |> Enum.reject(&is_nil/1)

      fallback_descendant_covers =
        descendant_ids
        |> Enum.map(fn bid -> books_meta |> Map.get(bid, {nil, nil}) |> elem(0) end)
        |> Enum.reject(&is_nil/1)

      preview_covers =
        (direct_covers ++ fallback_descendant_covers)
        |> Enum.uniq()
        |> Enum.take(4)

      authors =
        descendant_ids
        |> Enum.map(fn bid -> books_meta |> Map.get(bid, {nil, nil}) |> elem(1) end)
        |> Enum.reject(&(is_nil(&1) or &1 == ""))
        |> Enum.uniq()

      author =
        case authors do
          [single] -> single
          _ -> nil
        end

      CollectionSummary.from_collection(collection, %{
        item_count: length(direct_items),
        book_count: total_count,
        completed_count: completed_count,
        is_completed: total_count > 0 and completed_count == total_count,
        fallback_cover_s3_key: List.first(preview_covers),
        preview_cover_s3_keys: preview_covers,
        author: author,
        parent_collection_ids: parent_ids,
        last_played_at: last_played_at,
        next_book_id: next_book_id
      })
    end)
  end

  defp hydrate_collection_detail(collection, user_id) do
    [summary] = hydrate_collection_summaries([collection], user_id)

    items =
      from(ci in CollectionItem,
        where: ci.collection_id == ^collection.id,
        order_by: [asc: ci.position, asc_nulls_last: ci.sort_order, asc: ci.id],
        preload: [:child_collection, :book]
      )
      |> Repo.all()

    child_collections =
      items
      |> Enum.map(& &1.child_collection)
      |> Enum.reject(&is_nil/1)
      |> hydrate_collection_summaries(user_id)
      |> Map.new(&{&1.id, &1})

    hydrated_books =
      items
      |> Enum.map(& &1.book)
      |> Enum.reject(&is_nil/1)
      |> Repo.preload(collection_items: Books.book_collections_preload_query())
      |> Progress.attach_book_listen_state(user_id)
      |> Map.new(&{&1.id, &1})

    hydrated_items =
      Enum.map(items, fn
        %CollectionItem{child_collection_id: cid} = item when not is_nil(cid) ->
          %{item | child_collection: Map.get(child_collections, cid)}

        %CollectionItem{book_id: bid} = item when not is_nil(bid) ->
          %{item | book: Map.get(hydrated_books, bid)}

        item ->
          item
      end)

    next_book =
      case summary.next_book_id do
        nil -> nil
        bid -> Map.get(hydrated_books, bid) || Repo.get(Book, bid)
      end

    %{summary | collection_items: hydrated_items, next_book: next_book}
  end
end

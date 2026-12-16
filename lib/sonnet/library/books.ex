defmodule Sonnet.Library.Books do
  @moduledoc false

  import Ecto.Query, warn: false

  alias Ecto.Multi
  alias Sonnet.Library
  alias Sonnet.Library.Book
  alias Sonnet.Library.Chapter
  alias Sonnet.Library.Collection
  alias Sonnet.Library.CollectionItem
  alias Sonnet.Library.Collections
  alias Sonnet.Library.ListenProgress
  alias Sonnet.Library.MediaAsset
  alias Sonnet.Library.Progress
  alias Sonnet.Repo

  def create_media_asset!(s3_key) do
    Repo.insert!(MediaAsset.changeset(%MediaAsset{}, %{s3_key: s3_key}),
      on_conflict: [set: [s3_key: s3_key]],
      conflict_target: :s3_key,
      returning: true
    )
  end

  def s3_key_referenced?(s3_key) when is_binary(s3_key) do
    chapter_referenced? =
      Repo.exists?(
        from c in Chapter,
          join: ma in MediaAsset,
          on: c.media_asset_id == ma.id,
          where: ma.s3_key == ^s3_key
      )

    chapter_referenced? or
      Repo.exists?(from b in Book, where: b.cover_s3_key == ^s3_key) or
      Repo.exists?(from c in Collection, where: c.cover_s3_key == ^s3_key)
  end

  def s3_key_referenced?(_), do: false

  def create_book_with_chapters([], _book_metadata, _opts) do
    {:error, {:permanent, :no_chapters}}
  end

  def create_book_with_chapters(chapters_data, book_metadata, opts) when is_list(chapters_data) do
    book_metadata = book_metadata || %{}
    cover_s3_key = Keyword.get(opts, :cover_s3_key)
    source_keys_to_delete = Keyword.get(opts, :source_keys_to_delete, [])

    book_attrs = %{
      title: book_metadata["title"] || "Untitled Book",
      subtitle: book_metadata["subtitle"],
      author: book_metadata["author"],
      narrator: book_metadata["narrator"],
      description: book_metadata["description"],
      published_year: book_metadata["published_year"],
      publisher: book_metadata["publisher"],
      asin: book_metadata["asin"],
      isbn: book_metadata["isbn"],
      language: book_metadata["language"],
      genres: book_metadata["genres"] || [],
      cover_s3_key: cover_s3_key
    }

    collection_tag = extract_collection_tag(book_metadata)

    permanent_keys =
      chapters_data
      |> Enum.map(& &1.s3_key)
      |> then(fn keys -> if cover_s3_key, do: [cover_s3_key | keys], else: keys end)
      |> MapSet.new()

    cleanup_keys =
      source_keys_to_delete
      |> Enum.filter(&is_binary/1)
      |> Enum.uniq()
      |> Enum.reject(&MapSet.member?(permanent_keys, &1))

    Multi.new()
    |> Multi.insert(:book, Book.changeset(%Book{}, book_attrs))
    |> Multi.merge(fn %{book: book} -> build_chapters_multi(book, chapters_data) end)
    |> maybe_attach_collection(collection_tag)
    |> enqueue_source_cleanup_jobs(cleanup_keys)
    |> Repo.transaction()
    |> normalize_ingest_transaction_result()
  end

  def list_books(user_id \\ nil) do
    query =
      if user_id do
        from b in Book,
          left_join: lp in ListenProgress,
          on: lp.book_id == b.id and lp.user_id == ^user_id,
          select_merge: %{
            is_completed: fragment("coalesce(?, false)", lp.is_completed),
            last_played_at: lp.updated_at
          },
          order_by: [desc_nulls_last: lp.updated_at, asc: b.title]
      else
        from b in Book, order_by: [asc: b.title]
      end

    books =
      query
      |> Repo.all()
      |> Repo.preload(collection_items: book_collections_preload_query())

    if user_id do
      Progress.attach_book_progress_percents(books, user_id)
    else
      books
    end
  end

  def search_books(user_id, term) do
    pattern = "%#{String.downcase(term)}%"

    matching_collection_book_ids =
      from ci in CollectionItem,
        join: c in Collection,
        on: c.id == ci.collection_id,
        where: not is_nil(ci.book_id) and fragment("lower(?) like ?", c.name, ^pattern),
        select: ci.book_id

    from(b in Book,
      left_join: lp in ListenProgress,
      on: lp.book_id == b.id and lp.user_id == ^user_id,
      where:
        fragment("lower(?) like ?", b.title, ^pattern) or
          fragment("lower(coalesce(?, '')) like ?", b.subtitle, ^pattern) or
          fragment("lower(coalesce(?, '')) like ?", b.author, ^pattern) or
          fragment("lower(coalesce(?, '')) like ?", b.narrator, ^pattern) or
          fragment("lower(coalesce(?, '')) like ?", b.asin, ^pattern) or
          fragment("lower(coalesce(?, '')) like ?", b.isbn, ^pattern) or
          b.id in subquery(matching_collection_book_ids),
      select_merge: %{
        is_completed: fragment("coalesce(?, false)", lp.is_completed),
        last_played_at: lp.updated_at
      },
      order_by: [desc_nulls_last: lp.updated_at, asc: b.title]
    )
    |> Repo.all()
    |> Repo.preload(collection_items: book_collections_preload_query())
  end

  def get_book_with_status(id, user_id) do
    chapters_query = from c in Chapter, order_by: c.position, preload: [:media_asset]

    from(b in Book,
      where: b.id == ^id,
      left_join: lp in ListenProgress,
      on: lp.book_id == b.id and lp.user_id == ^user_id,
      select_merge: %{
        is_completed: fragment("coalesce(?, false)", lp.is_completed),
        last_played_at: lp.updated_at
      }
    )
    |> Repo.one()
    |> case do
      nil ->
        nil

      book ->
        book =
          Repo.preload(book,
            chapters: chapters_query,
            collection_items: book_collections_preload_query()
          )

        [hydrated] = Progress.attach_book_progress_percents([book], user_id)
        hydrated
    end
  end

  def get_book!(id) do
    chapters_query = from c in Chapter, order_by: c.position, preload: [:media_asset]

    Repo.get!(Book, id)
    |> Repo.preload(
      chapters: chapters_query,
      collection_items: book_collections_preload_query()
    )
  end

  def get_book(id) do
    chapters_query = from c in Chapter, order_by: c.position, preload: [:media_asset]

    case Repo.get(Book, id) do
      nil ->
        nil

      book ->
        Repo.preload(book,
          chapters: chapters_query,
          collection_items: book_collections_preload_query()
        )
    end
  end

  def update_book(id, attrs) do
    book = get_book!(id)

    update_book_multi(book, attrs)
    |> Repo.transaction()
    |> case do
      {:ok, %{book: updated_book}} ->
        Library.broadcast_books_updated()
        {:ok, Repo.preload(updated_book, collection_items: book_collections_preload_query())}

      {:error, :book, changeset, _changes} ->
        {:error, changeset}

      {:error, _step, reason, _changes} ->
        {:error, reason}
    end
  end

  @doc """
  Atomically updates a book's metadata (plus old cover cleanup) and optionally
  places it in a series collection in a single transaction with one broadcast.
  """
  def apply_book_metadata(id, attrs, series \\ nil) do
    multi =
      Multi.new()
      |> Multi.run(:existing_book, fn repo, _ ->
        case repo.one(from b in Book, where: b.id == ^id, lock: "FOR UPDATE") do
          nil -> {:error, :not_found}
          book -> {:ok, book}
        end
      end)
      |> Multi.merge(fn %{existing_book: book} ->
        if map_size(attrs) == 0 do
          Multi.put(Multi.new(), :book, book)
        else
          update_book_multi(book, attrs)
        end
      end)
      |> maybe_merge_series(series)

    case Repo.transaction(multi) do
      {:ok, %{book: updated_book}} ->
        Library.broadcast_books_updated()
        {:ok, get_book!(updated_book.id)}

      {:error, :book, changeset, _changes} ->
        maybe_cleanup_orphaned_cover(attrs)
        {:error, changeset}

      {:error, _step, reason, _changes} ->
        maybe_cleanup_orphaned_cover(attrs)
        {:error, reason}
    end
  end

  defp update_book_multi(%Book{} = book, attrs) do
    old_cover_key = book.cover_s3_key

    Multi.new()
    |> Multi.update(:book, Book.changeset(book, attrs))
    |> Multi.merge(fn %{book: updated_book} ->
      enqueue_cover_cleanup_if_changed(old_cover_key, updated_book.cover_s3_key)
    end)
  end

  defp maybe_merge_series(multi, nil), do: multi

  defp maybe_merge_series(multi, %{name: name} = series) do
    Multi.merge(multi, fn %{book: updated_book} ->
      Collections.put_book_in_series_multi(name, updated_book.id,
        sequence: Map.get(series, :position),
        sort_order: Map.get(series, :sort_key),
        description: Map.get(series, :description)
      )
    end)
  end

  defp maybe_cleanup_orphaned_cover(attrs) do
    case Map.get(attrs, "cover_s3_key") || Map.get(attrs, :cover_s3_key) do
      key when is_binary(key) and key != "" ->
        Oban.insert(
          Sonnet.Workers.S3ObjectCleanup.new(%{
            "s3_key" => key,
            "only_if_unreferenced" => true
          })
        )

      _ ->
        :ok
    end
  end

  def delete_book(id) do
    case Repo.get(Book, id) do
      nil ->
        {:error, :not_found}

      book ->
        multi =
          Multi.delete_all(Multi.new(), :delete_book, from(b in Book, where: b.id == ^id))
          |> maybe_enqueue_cover_cleanup(book.cover_s3_key)

        case Repo.transaction(multi) do
          {:ok, %{delete_book: {1, _}}} ->
            Library.broadcast_books_updated()
            {:ok, nil}

          {:ok, %{delete_book: {0, _}}} ->
            {:error, :not_found}
        end
    end
  end

  def book_collections_preload_query do
    from ci in CollectionItem,
      join: c in assoc(ci, :collection),
      order_by: [asc: fragment("lower(?)", c.name)],
      preload: [collection: c]
  end

  def enqueue_cover_cleanup_if_changed(old_cover_key, new_cover_key) do
    if is_binary(old_cover_key) and old_cover_key != new_cover_key do
      Oban.insert(
        Multi.new(),
        :cleanup_old_cover,
        Sonnet.Workers.S3ObjectCleanup.new(%{
          "s3_key" => old_cover_key,
          "only_if_unreferenced" => true
        })
      )
    else
      Multi.new()
    end
  end

  def maybe_enqueue_cover_cleanup(multi, cover_s3_key) when is_binary(cover_s3_key) do
    Oban.insert(
      multi,
      :cleanup_cover,
      Sonnet.Workers.S3ObjectCleanup.new(%{
        "s3_key" => cover_s3_key,
        "only_if_unreferenced" => true
      })
    )
  end

  def maybe_enqueue_cover_cleanup(multi, _), do: multi

  defp build_chapters_multi(book, chapters_data) do
    {chapters_multi, _total_ms} =
      chapters_data
      |> Enum.with_index()
      |> Enum.reduce({Multi.new(), 0}, fn {%{
                                             s3_key: s3_key,
                                             title: chapter_title,
                                             duration_ms: duration_ms
                                           }, index},
                                          {multi, cumulative_start} ->
        asset_name = "get_or_insert_media_asset_#{index}"
        chapter_name = "insert_chapter_#{index}"
        cumulative_end = cumulative_start + duration_ms

        updated_multi =
          Multi.insert(
            multi,
            asset_name,
            MediaAsset.changeset(%MediaAsset{}, %{s3_key: s3_key}),
            on_conflict: [set: [s3_key: s3_key]],
            conflict_target: :s3_key,
            returning: true
          )
          |> Multi.run(chapter_name, fn repo, %{^asset_name => asset} ->
            chapter_changeset =
              Chapter.changeset(%Chapter{}, %{
                position: index,
                title: chapter_title || "Chapter #{index + 1}",
                start_ms: cumulative_start,
                end_ms: cumulative_end,
                duration_ms: duration_ms,
                book_id: book.id,
                media_asset_id: asset.id
              })

            repo.insert(chapter_changeset)
          end)

        {updated_multi, cumulative_end}
      end)

    chapters_multi
  end

  defp extract_collection_tag(book_metadata) do
    name = trim_optional(book_metadata["collection"]) || trim_optional(book_metadata["series"])

    sequence =
      trim_optional(book_metadata["collection_sequence"]) ||
        trim_optional(book_metadata["series_sequence"])

    if name, do: {name, sequence}, else: nil
  end

  defp maybe_attach_collection(multi, nil), do: multi

  defp maybe_attach_collection(multi, {name, sequence}) do
    Multi.run(multi, :collection_item, fn repo, %{book: book} ->
      with {:ok, collection} <- Collections.find_or_create_in_repo(repo, name) do
        pos = Collections.next_position(collection.id, repo)

        %CollectionItem{}
        |> CollectionItem.changeset(%{
          collection_id: collection.id,
          book_id: book.id,
          position: pos,
          sequence: sequence
        })
        |> repo.insert()
      end
    end)
  end

  defp enqueue_source_cleanup_jobs(multi, cleanup_keys) do
    cleanup_keys
    |> Enum.with_index()
    |> Enum.reduce(multi, fn {s3_key, index}, acc ->
      Oban.insert(
        acc,
        "cleanup_source_#{index}",
        Sonnet.Workers.S3ObjectCleanup.new(%{
          "s3_key" => s3_key,
          "only_if_unreferenced" => false
        })
      )
    end)
  end

  defp normalize_ingest_transaction_result({:ok, changes}), do: {:ok, changes}

  defp normalize_ingest_transaction_result({:error, failed_op, failed_value, changes}) do
    {:error, {:transaction_failed, failed_op, failed_value, changes}}
  end

  defp trim_optional(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp trim_optional(_), do: nil
end

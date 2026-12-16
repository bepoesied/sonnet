defmodule Sonnet.Library.Progress do
  @moduledoc false

  import Ecto.Query, warn: false

  alias Sonnet.Library.Book
  alias Sonnet.Library.Books
  alias Sonnet.Library.Chapter
  alias Sonnet.Library.Collection
  alias Sonnet.Library.Collections
  alias Sonnet.Library.ListenProgress
  alias Sonnet.Repo

  def get_listen_progress(user_id, book_id) do
    Repo.get_by(ListenProgress, user_id: user_id, book_id: book_id)
    |> Repo.preload(chapter: [:media_asset])
  end

  def save_listen_progress(
        user_id,
        book_id,
        chapter_id,
        offset_ms,
        is_completed \\ nil,
        updated_at \\ nil
      ) do
    if chapter_belongs_to_book?(chapter_id, book_id) do
      updated_at = updated_at || DateTime.utc_now()

      attrs = %{
        user_id: user_id,
        book_id: book_id,
        chapter_id: chapter_id,
        offset_ms: offset_ms,
        is_completed: false,
        updated_at: DateTime.truncate(updated_at, :second)
      }

      attrs =
        if is_nil(is_completed), do: attrs, else: Map.put(attrs, :is_completed, is_completed)

      case get_listen_progress(user_id, book_id) do
        nil ->
          %ListenProgress{}
          |> ListenProgress.changeset(attrs)
          |> Repo.insert()

        %ListenProgress{updated_at: existing_updated_at} = progress ->
          if DateTime.compare(attrs.updated_at, existing_updated_at) == :lt do
            {:ok, progress}
          else
            progress
            |> ListenProgress.changeset(attrs)
            |> Repo.update()
          end
      end
    else
      {:error, :chapter_not_found}
    end
  end

  def mark_book_complete(user_id, book_id, chapter_id) do
    save_listen_progress(user_id, book_id, chapter_id, 0, true)
  end

  def mark_book_incomplete(user_id, book_id) do
    case get_listen_progress(user_id, book_id) do
      nil ->
        {:ok, nil}

      progress ->
        save_listen_progress(user_id, book_id, progress.chapter_id, progress.offset_ms, false)
    end
  end

  def clear_listen_progress(user_id, book_id)
      when is_integer(user_id) and is_integer(book_id) do
    from(lp in ListenProgress, where: lp.user_id == ^user_id and lp.book_id == ^book_id)
    |> Repo.delete_all()

    :ok
  end

  def mark_collection_complete(user_id, collection_id)
      when is_integer(user_id) and is_integer(collection_id) do
    book_ids = Collections.descendant_book_ids(collection_id)

    first_chapters =
      if book_ids == [] do
        %{}
      else
        from(c in Chapter,
          where: c.book_id in ^book_ids,
          order_by: [asc: c.position],
          select: {c.book_id, c.id}
        )
        |> Repo.all()
        |> Enum.reduce(%{}, fn {bid, cid}, acc -> Map.put_new(acc, bid, cid) end)
      end

    Enum.each(book_ids, fn book_id ->
      chapter_id =
        case get_listen_progress(user_id, book_id) do
          %ListenProgress{chapter_id: cid} -> cid
          nil -> Map.get(first_chapters, book_id)
        end

      if chapter_id do
        mark_book_complete(user_id, book_id, chapter_id)
      end
    end)

    :ok
  end

  def mark_collection_incomplete(user_id, collection_id)
      when is_integer(user_id) and is_integer(collection_id) do
    collection_id
    |> Collections.descendant_book_ids()
    |> Enum.each(&mark_book_incomplete(user_id, &1))

    :ok
  end

  def list_continue_listening(user_id) when is_integer(user_id) do
    progress_rows =
      from(lp in ListenProgress,
        join: b in Book,
        on: b.id == lp.book_id,
        join: ch in Chapter,
        on: ch.id == lp.chapter_id,
        where:
          lp.user_id == ^user_id and lp.is_completed == false and ch.start_ms + lp.offset_ms > 0,
        order_by: [desc: lp.updated_at],
        select: {b, ch.start_ms, lp.offset_ms}
      )
      |> Repo.all()

    book_ids = Enum.map(progress_rows, fn {b, _, _} -> b.id end)
    durations_by_book = total_duration_ms_by_book(book_ids)
    locations_by_book = Collections.book_location_labels(book_ids)

    books =
      progress_rows
      |> Enum.map(&elem(&1, 0))
      |> Repo.preload(collection_items: Books.book_collections_preload_query())
      |> Map.new(&{&1.id, &1})

    Enum.map(progress_rows, fn {raw_book, start_ms, offset_ms} ->
      book = Map.fetch!(books, raw_book.id)
      total_ms = Map.get(durations_by_book, book.id, 0)
      listened_ms = max(start_ms + offset_ms, 0)

      pct =
        if total_ms > 0 do
          min(99, max(1, round(listened_ms / total_ms * 100)))
        else
          0
        end

      %{
        book
        | is_completed: false,
          progress_percent: pct,
          location_label: Map.get(locations_by_book, book.id)
      }
    end)
  end

  def completed_book_id_set(nil, _book_ids), do: MapSet.new()
  def completed_book_id_set(_user_id, []), do: MapSet.new()

  def completed_book_id_set(user_id, book_ids) do
    ids = Enum.uniq(book_ids)

    from(lp in ListenProgress,
      where: lp.user_id == ^user_id and lp.book_id in ^ids and lp.is_completed == true,
      select: lp.book_id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  def book_progress_percents_map(nil, _book_ids), do: %{}
  def book_progress_percents_map(_user_id, []), do: %{}

  def book_progress_percents_map(user_id, book_ids) do
    ids = Enum.uniq(book_ids)

    rows =
      from(lp in ListenProgress,
        join: ch in Chapter,
        on: ch.id == lp.chapter_id,
        where: lp.user_id == ^user_id and lp.book_id in ^ids and lp.is_completed == false,
        select: {lp.book_id, ch.start_ms, lp.offset_ms}
      )
      |> Repo.all()

    durations = total_duration_ms_by_book(Enum.map(rows, &elem(&1, 0)))

    Map.new(rows, fn {bid, start_ms, offset_ms} ->
      total = Map.get(durations, bid, 0)

      pct =
        if total > 0, do: min(99, max(1, round((start_ms + offset_ms) / total * 100))), else: 0

      {bid, pct}
    end)
  end

  def attach_book_progress_percents(books, user_id) do
    pcts = book_progress_percents_map(user_id, Enum.map(books, & &1.id))
    Enum.map(books, &%{&1 | progress_percent: Map.get(pcts, &1.id, 0)})
  end

  def latest_activity_maps(nil), do: %{books: %{}, collections: %{}}

  def latest_activity_maps(user_id) do
    book_times =
      from(lp in ListenProgress,
        where: lp.user_id == ^user_id,
        select: {lp.book_id, lp.updated_at}
      )
      |> Repo.all()
      |> Map.new()

    all_items = Collections.all_collection_items_light()
    items_by_parent = Enum.group_by(all_items, & &1.collection_id)
    col_ids = Repo.all(from c in Collection, select: c.id)

    collection_times =
      Enum.reduce(col_ids, %{}, fn cid, acc ->
        latest =
          cid
          |> Collections.collect_descendant_books(items_by_parent, MapSet.new())
          |> elem(0)
          |> Enum.map(&Map.get(book_times, &1))
          |> Enum.reject(&is_nil/1)
          |> Enum.max(DateTime, fn -> nil end)

        if latest, do: Map.put(acc, cid, latest), else: acc
      end)

    %{books: book_times, collections: collection_times}
  end

  defp chapter_belongs_to_book?(chapter_id, book_id)
       when is_integer(chapter_id) and is_integer(book_id) do
    Repo.exists?(from c in Chapter, where: c.id == ^chapter_id and c.book_id == ^book_id)
  end

  defp chapter_belongs_to_book?(_, _), do: false

  defp total_duration_ms_by_book([]), do: %{}

  defp total_duration_ms_by_book(book_ids) do
    from(c in Chapter,
      where: c.book_id in ^book_ids,
      group_by: c.book_id,
      select: {c.book_id, sum(c.duration_ms)}
    )
    |> Repo.all()
    |> Map.new(fn {bid, sum} -> {bid, sum || 0} end)
  end
end

defmodule SonnetWeb.BookSerializer do
  alias Sonnet.Library
  alias Sonnet.Library.Collection
  alias Sonnet.Library.CollectionItem
  alias Sonnet.Library.CollectionSummary
  alias Sonnet.Library.Progress

  def api_summary(book, opts \\ []) do
    %{
      id: book.id,
      title: book.title,
      subtitle: book.subtitle,
      author: book.author,
      narrator: book.narrator,
      description: book.description,
      published_year: book.published_year,
      publisher: book.publisher,
      asin: book.asin,
      isbn: book.isbn,
      language: book.language,
      genres: book.genres || [],
      cover_url: cover_url(book, opts),
      is_completed: book.is_completed,
      progress_percent: Progress.book_progress_percent(book.is_completed, book.progress_percent),
      last_played_at: book.last_played_at,
      inserted_at: book.inserted_at,
      collections: book_collections_summary(book)
    }
  end

  def api_detail(book, progress \\ nil, opts \\ []) do
    book
    |> api_summary(opts)
    |> Map.put(:chapters, Enum.map(book.chapters, &player_chapter(&1, opts)))
    |> Map.put(:progress, progress(progress))
  end

  def player_detail(book, progress, opts \\ []) do
    book
    |> api_summary(opts)
    |> Map.put(:chapters, Enum.map(book.chapters, &player_chapter(&1, opts)))
    |> Map.put(:progress, player_progress(progress))
  end

  def collection_summary(%CollectionSummary{} = collection, opts \\ []) do
    preview_urls =
      (collection.preview_cover_s3_keys || [])
      |> Enum.map(&url_for(&1, opts))

    parent_ids = collection.parent_collection_ids

    %{
      id: collection.id,
      name: collection.name,
      author: collection.author,
      description: collection.description,
      cover_url: optional_url(CollectionSummary.custom_cover_s3_key(collection), opts),
      preview_cover_urls: preview_urls,
      parent_collection_ids: parent_ids,
      is_top_level: CollectionSummary.top_level?(collection),
      item_count: collection.item_count,
      book_count: collection.book_count,
      completed_count: collection.completed_count,
      is_completed: collection.is_completed,
      inserted_at: collection.inserted_at,
      last_played_at: collection.last_played_at
    }
  end

  def collection_detail(%CollectionSummary{} = collection, opts \\ []) do
    items =
      case collection.collection_items do
        list when is_list(list) ->
          Enum.map(list, &collection_item(&1, opts))

        _ ->
          []
      end

    collection
    |> collection_summary(opts)
    |> Map.put(:next_book_id, collection.next_book_id)
    |> Map.put(:items, items)
  end

  def progress(nil) do
    %{
      chapter_id: nil,
      offset_ms: 0,
      updated_at: nil,
      is_completed: false
    }
  end

  def progress(progress) do
    %{
      chapter_id: progress.chapter_id,
      offset_ms: progress.offset_ms,
      updated_at: progress.updated_at,
      is_completed: progress.is_completed
    }
  end

  defp collection_item(
         %CollectionItem{child_collection: %CollectionSummary{} = child} = item,
         opts
       ) do
    %{
      id: item.id,
      type: "collection",
      position: item.position,
      sequence: item.sequence,
      sort_order: item.sort_order,
      collection: collection_summary(child, opts)
    }
  end

  defp collection_item(%CollectionItem{book: book} = item, opts) when not is_nil(book) do
    %{
      id: item.id,
      type: "book",
      position: item.position,
      sequence: item.sequence,
      sort_order: item.sort_order,
      book: api_summary(book, opts)
    }
  end

  defp book_collections_summary(%{collection_items: entries}) when is_list(entries) do
    Enum.flat_map(entries, fn
      %CollectionItem{collection: %Collection{} = col} = ci ->
        [
          %{
            id: col.id,
            name: col.name,
            sequence: ci.sequence,
            sort_order: ci.sort_order
          }
        ]

      _ ->
        []
    end)
  end

  defp book_collections_summary(_), do: []

  defp api_chapter(chapter) do
    %{
      id: chapter.id,
      title: chapter.title,
      position: chapter.position,
      start_ms: chapter.start_ms,
      end_ms: chapter.end_ms,
      duration_ms: chapter.duration_ms,
      media_asset_id: chapter.media_asset_id
    }
  end

  defp player_chapter(chapter, opts) do
    chapter
    |> api_chapter()
    |> Map.put(:audio_url, url_for(chapter.media_asset.s3_key, opts))
  end

  defp player_progress(nil), do: nil

  defp player_progress(progress) do
    %{
      chapter_id: progress.chapter_id,
      offset_ms: progress.offset_ms,
      updated_at: progress.updated_at
    }
  end

  defp cover_url(%{cover_s3_key: s3_key}, opts), do: optional_url(s3_key, opts)

  defp optional_url(nil, _opts), do: nil
  defp optional_url("", _opts), do: nil
  defp optional_url(s3_key, opts), do: url_for(s3_key, opts)

  defp url_for(s3_key, opts) do
    url_fun = Keyword.get(opts, :url_fun, &Library.presigned_url/1)
    url_fun.(s3_key)
  end
end

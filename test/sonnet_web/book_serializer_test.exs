defmodule SonnetWeb.BookSerializerTest do
  use ExUnit.Case, async: true

  alias Sonnet.Library.Book
  alias Sonnet.Library.Chapter
  alias Sonnet.Library.Collection
  alias Sonnet.Library.CollectionItem
  alias Sonnet.Library.ListenProgress
  alias Sonnet.Library.MediaAsset
  alias SonnetWeb.BookSerializer

  @updated_at ~U[2026-01-02 03:04:05Z]

  test "api_summary/2 returns the list payload without chapters" do
    assert BookSerializer.api_summary(book(), url_fun: &test_url/1) == %{
             id: 1,
             title: "Book Title",
             subtitle: "Book Subtitle",
             author: "Author Name",
             narrator: "Narrator Name",
             description: "Book description",
             published_year: 2020,
             publisher: "Test Publisher",
             asin: "B08G9PRS1K",
             isbn: "9780765326355",
             language: "English",
             genres: ["Fantasy"],
             cover_url: "/media/covers/book.jpg",
             is_completed: true,
             collections: [
               %{
                 id: 10,
                 name: "Epic Series",
                 sequence: "1",
                 sort_order: 1.0
               }
             ]
           }
  end

  test "api_detail/3 returns playback chapter data and API progress" do
    detail = BookSerializer.api_detail(book(), progress(), url_fun: &test_url/1)

    assert detail.id == 1
    assert detail.title == "Book Title"
    assert detail.subtitle == "Book Subtitle"
    assert detail.asin == "B08G9PRS1K"

    assert detail.collections == [
             %{id: 10, name: "Epic Series", sequence: "1", sort_order: 1.0}
           ]

    assert detail.chapters == [
             %{
               id: 2,
               title: "Chapter 1",
               position: 0,
               start_ms: 0,
               end_ms: 1_000,
               duration_ms: 1_000,
               media_asset_id: 3,
               audio_url: "/media/books/chapter-1.mp3"
             }
           ]

    assert detail.progress == %{
             chapter_id: 2,
             offset_ms: 500,
             updated_at: @updated_at,
             is_completed: false
           }
  end

  test "player_detail/3 returns audio URLs and player progress" do
    detail = BookSerializer.player_detail(book(), progress(), url_fun: &test_url/1)

    assert detail.id == 1
    assert detail.cover_url == "/media/covers/book.jpg"
    assert length(detail.chapters) == 1

    assert detail.progress == %{
             chapter_id: 2,
             offset_ms: 500,
             updated_at: @updated_at
           }
  end

  test "collection_summary/2 and collection_detail/2 serialize nested collections and books" do
    child_collection = %Collection{
      id: 10,
      name: "Epic Series",
      description: nil,
      cover_s3_key: nil,
      fallback_cover_s3_key: "covers/book.jpg",
      preview_cover_s3_keys: ["covers/book.jpg"],
      item_count: 1,
      book_count: 1,
      completed_count: 1,
      is_completed: true
    }

    collection = %Collection{
      id: 5,
      name: "The Cosmere",
      description: "Shared universe",
      cover_s3_key: "covers/cosmere.jpg",
      preview_cover_s3_keys: ["covers/book.jpg"],
      item_count: 2,
      book_count: 2,
      completed_count: 1,
      is_completed: false,
      collection_items: [
        %CollectionItem{
          id: 100,
          position: 0,
          sequence: "1",
          sort_order: 1.0,
          child_collection: child_collection,
          book: nil
        },
        %CollectionItem{
          id: 101,
          position: 1,
          sequence: "2",
          sort_order: 2.0,
          child_collection: nil,
          book: book()
        }
      ]
    }

    assert BookSerializer.collection_summary(collection, url_fun: &test_url/1) == %{
             id: 5,
             name: "The Cosmere",
             description: "Shared universe",
             cover_url: "/media/covers/cosmere.jpg",
             preview_cover_urls: ["/media/covers/book.jpg"],
             item_count: 2,
             book_count: 2,
             completed_count: 1,
             is_completed: false
           }

    detail = BookSerializer.collection_detail(collection, url_fun: &test_url/1)
    assert [first, second] = detail.items
    assert first.type == "collection"
    assert first.sequence == "1"
    assert first.collection.id == 10
    assert first.collection.is_completed == true
    assert second.type == "book"
    assert second.sequence == "2"
    assert second.book.id == 1
  end

  test "progress/1 returns the API default when progress is missing" do
    assert BookSerializer.progress(nil) == %{
             chapter_id: nil,
             offset_ms: 0,
             updated_at: nil,
             is_completed: false
           }
  end

  test "progress/1 returns API progress including completion state" do
    assert BookSerializer.progress(progress()) == %{
             chapter_id: 2,
             offset_ms: 500,
             updated_at: @updated_at,
             is_completed: false
           }
  end

  defp book do
    %Book{
      id: 1,
      title: "Book Title",
      subtitle: "Book Subtitle",
      author: "Author Name",
      narrator: "Narrator Name",
      description: "Book description",
      published_year: 2020,
      publisher: "Test Publisher",
      asin: "B08G9PRS1K",
      isbn: "9780765326355",
      language: "English",
      genres: ["Fantasy"],
      cover_s3_key: "covers/book.jpg",
      is_completed: true,
      collection_items: [
        %CollectionItem{
          id: 20,
          sequence: "1",
          sort_order: 1.0,
          collection: %Collection{id: 10, name: "Epic Series"}
        }
      ],
      chapters: [
        %Chapter{
          id: 2,
          title: "Chapter 1",
          position: 0,
          start_ms: 0,
          end_ms: 1_000,
          duration_ms: 1_000,
          media_asset_id: 3,
          media_asset: %MediaAsset{id: 3, s3_key: "books/chapter-1.mp3"}
        }
      ]
    }
  end

  defp progress do
    %ListenProgress{
      chapter_id: 2,
      offset_ms: 500,
      updated_at: @updated_at,
      is_completed: false
    }
  end

  defp test_url(s3_key), do: "/media/#{s3_key}"
end

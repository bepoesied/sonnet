defmodule Sonnet.LibraryCollectionsTest do
  use Sonnet.DataCase, async: true
  use Oban.Testing, repo: Sonnet.Repo

  alias Sonnet.Accounts
  alias Sonnet.Library
  alias Sonnet.Library.Book
  alias Sonnet.Library.Chapter
  alias Sonnet.Library.CollectionItem
  alias Sonnet.Workers.S3ObjectCleanup

  describe "CollectionItem.parse_sort_order/1" do
    test "parses integers, decimals, prefixes, and non-numeric strings" do
      assert CollectionItem.parse_sort_order("1") == 1.0
      assert CollectionItem.parse_sort_order("2.5") == 2.5
      assert CollectionItem.parse_sort_order("0.5") == 0.5
      assert CollectionItem.parse_sort_order("Book 10") == 10.0
      assert CollectionItem.parse_sort_order("1-3") == 1.0
      assert CollectionItem.parse_sort_order("Prequel") == nil
      assert CollectionItem.parse_sort_order("") == nil
      assert CollectionItem.parse_sort_order(nil) == nil
    end
  end

  describe "ingest metadata and auto-collection creation" do
    test "persists extended book metadata and links case-insensitive collections" do
      chapters = [%{s3_key: "books/w1.m4b", title: "Ch 1", duration_ms: 1_000}]

      assert {:ok, %{book: book1}} =
               Library.create_book_with_chapters(chapters, %{
                 "title" => "The Way of Kings",
                 "subtitle" => "Book One",
                 "author" => "Brandon Sanderson",
                 "narrator" => "Michael Kramer",
                 "published_year" => 2010,
                 "publisher" => "Macmillan Audio",
                 "asin" => "B003ZWFO7E",
                 "isbn" => "9780765326355",
                 "language" => "English",
                 "genres" => ["Fantasy", "Epic"],
                 "series" => "The Stormlight Archive",
                 "series_sequence" => "1"
               })

      assert book1.subtitle == "Book One"
      assert book1.published_year == 2010
      assert book1.asin == "B003ZWFO7E"
      assert book1.isbn == "9780765326355"
      assert book1.genres == ["Fantasy", "Epic"]

      assert {:ok, %{book: book2}} =
               Library.create_book_with_chapters(
                 [%{s3_key: "books/w2.m4b", title: "Ch 1", duration_ms: 1_000}],
                 %{
                   "title" => "Words of Radiance",
                   "collection" => "the stormlight archive",
                   "collection_sequence" => "2"
                 }
               )

      assert [col] = Library.list_collections()
      assert col.name == "The Stormlight Archive"
      assert col.book_count == 2

      loaded = Library.get_collection!(col.id)
      assert Enum.map(loaded.collection_items, & &1.book.id) == [book1.id, book2.id]
      assert Enum.map(loaded.collection_items, & &1.sequence) == ["1", "2"]
    end
  end

  describe "arbitrarily nested collections, many-to-many, and cycle prevention" do
    test "supports 3-level nesting, multi-collection membership, cycle checks, and bulk completion" do
      user = user_fixture()

      {:ok, cosmere} = Library.create_collection(%{name: "The Cosmere"})
      {:ok, mistborn} = Library.create_collection(%{name: "Mistborn"})
      {:ok, era1} = Library.create_collection(%{name: "Era 1"})
      {:ok, favorites} = Library.create_collection(%{name: "Favorites"})

      {fe, fe_ch} =
        book_with_chapter_fixture("The Final Empire",
          author: "Brandon Sanderson",
          cover_s3_key: "covers/fe.jpg"
        )

      {woa, _} =
        book_with_chapter_fixture("The Well of Ascension",
          author: "Brandon Sanderson",
          cover_s3_key: "covers/woa.jpg"
        )

      {warb, _} =
        book_with_chapter_fixture("Warbreaker",
          author: "Brandon Sanderson",
          cover_s3_key: "covers/warb.jpg"
        )

      {:ok, _} = Library.add_book_to_collection(era1.id, fe.id, sequence: "1")
      {:ok, _} = Library.add_book_to_collection(era1.id, woa.id, sequence: "2")
      {:ok, _} = Library.add_collection_to_collection(mistborn.id, era1.id, sequence: "1")
      {:ok, _} = Library.add_collection_to_collection(cosmere.id, mistborn.id)
      {:ok, _} = Library.add_book_to_collection(cosmere.id, warb.id)

      # Many-to-many: same book in both Era 1 and Favorites
      {:ok, _} = Library.add_book_to_collection(favorites.id, fe.id)

      # Cycle prevention: direct self-cycle and 3-level ancestor cycle both rejected
      assert {:error, :cycle_detected} =
               Library.add_collection_to_collection(cosmere.id, cosmere.id)

      assert {:error, :cycle_detected} =
               Library.add_collection_to_collection(era1.id, cosmere.id)

      assert {:error, :cycle_detected} =
               Library.add_collection_to_collection(mistborn.id, cosmere.id)

      # Recursive counts and 2x2 mosaic preview covers
      detail = Library.get_collection!(cosmere.id, user.id)
      assert detail.item_count == 2
      assert detail.book_count == 3
      assert detail.completed_count == 0
      assert detail.is_completed == false
      assert detail.author == "Brandon Sanderson"
      assert detail.next_book_id == fe.id
      assert detail.next_book.id == fe.id
      assert detail.next_book.title == "The Final Empire"
      assert "covers/fe.jpg" in detail.preview_cover_s3_keys
      assert "covers/warb.jpg" in detail.preview_cover_s3_keys

      # Breadcrumbs: default walk & explicit path
      assert Enum.map(Library.collection_breadcrumbs(era1.id), & &1.id) == [
               cosmere.id,
               mistborn.id
             ]

      assert Enum.map(Library.collection_breadcrumbs(era1.id, [cosmere.id, mistborn.id]), & &1.id) ==
               [cosmere.id, mistborn.id]

      # Mark entire nested collection completed & incomplete
      assert :ok = Library.mark_collection_complete(user.id, cosmere.id)
      completed_cosmere = Library.get_collection!(cosmere.id, user.id)
      assert completed_cosmere.completed_count == 3
      assert completed_cosmere.is_completed == true

      # Favorites also reflects fe as completed
      fav_detail = Library.get_collection!(favorites.id, user.id)
      assert fav_detail.completed_count == 1
      assert fav_detail.is_completed == true

      assert :ok = Library.mark_collection_incomplete(user.id, mistborn.id)
      partial_cosmere = Library.get_collection!(cosmere.id, user.id)
      assert partial_cosmere.completed_count == 1
      assert partial_cosmere.is_completed == false

      # Continue Listening + clear_listen_progress
      {:ok, _} = Library.save_listen_progress(user.id, fe.id, fe_ch.id, 500)
      assert [active] = Library.list_continue_listening(user.id)
      assert active.id == fe.id
      assert active.progress_percent == 50

      assert :ok = Library.clear_listen_progress(user.id, fe.id)
      assert Library.list_continue_listening(user.id) == []
    end

    test "reorders items, updates sequences, and validates single-target" do
      {:ok, parent} = Library.create_collection(%{name: "Parent"})
      {:ok, child} = Library.create_collection(%{name: "Child"})
      {b1, _} = book_with_chapter_fixture("Book A")
      {b2, _} = book_with_chapter_fixture("Book B")

      {:ok, _} = Library.add_collection_to_collection(parent.id, child.id)
      {:ok, _} = Library.add_book_to_collection(parent.id, b1.id)
      {:ok, _} = Library.add_book_to_collection(parent.id, b2.id)

      detail = Library.get_collection!(parent.id)
      [i1, i2, i3] = detail.collection_items

      assert :ok = Library.reorder_collection_items(parent.id, [i3.id, i1.id, i2.id])
      assert {:ok, _} = Library.update_collection_item(i3.id, %{sequence: "1.5"})

      reloaded = Library.get_collection!(parent.id)
      assert Enum.map(reloaded.collection_items, & &1.id) == [i3.id, i1.id, i2.id]
      assert hd(reloaded.collection_items).sequence == "1.5"
      assert hd(reloaded.collection_items).sort_order == 1.5

      changeset =
        CollectionItem.changeset(%CollectionItem{}, %{
          collection_id: parent.id,
          child_collection_id: child.id,
          book_id: b1.id
        })

      refute changeset.valid?
    end

    test "tracks collection cover references and cleans up on update/delete" do
      {:ok, col} =
        Library.create_collection(%{name: "Discworld", cover_s3_key: "covers/dw-1.jpg"})

      assert Library.s3_key_referenced?("covers/dw-1.jpg")

      {:ok, _} = Library.update_collection(col.id, %{cover_s3_key: "covers/dw-2.jpg"})

      assert_enqueued(
        worker: S3ObjectCleanup,
        args: %{"s3_key" => "covers/dw-1.jpg", "only_if_unreferenced" => true}
      )

      {:ok, nil} = Library.delete_collection(col.id)

      assert_enqueued(
        worker: S3ObjectCleanup,
        args: %{"s3_key" => "covers/dw-2.jpg", "only_if_unreferenced" => true}
      )
    end
  end

  describe "unified shelf sorting & search" do
    test "omits grouped items, sorts alphabetically by default (ignoring The/A/An), and supports sort modes" do
      user = user_fixture()
      {:ok, cosmere} = Library.create_collection(%{name: "The Cosmere"})
      {:ok, stormlight} = Library.create_collection(%{name: "Stormlight Archive"})
      {:ok, dune_col} = Library.create_collection(%{name: "Dune"})

      {wok, wok_ch} =
        book_with_chapter_fixture("The Way of Kings", author: "Brandon Sanderson")

      {dune, _} = book_with_chapter_fixture("Dune", author: "Frank Herbert")
      {apple, apple_ch} = book_with_chapter_fixture("An Apple Story", author: "Zelda Author")
      {_zebra, _} = book_with_chapter_fixture("Zebra Tales", author: "Aaron Author")

      {:ok, _} = Library.add_book_to_collection(stormlight.id, wok.id, sequence: "1")
      {:ok, _} = Library.add_collection_to_collection(cosmere.id, stormlight.id)
      {:ok, _} = Library.add_book_to_collection(dune_col.id, dune.id, sequence: "1")

      # Top-level items only: An Apple Story, The Cosmere, Dune, Zebra Tales
      alpha = Library.list_shelf_items(user.id, :alpha_asc)

      assert Enum.map(alpha, fn
               {:collection, c} -> c.name
               {:book, b} -> b.title
             end) == ["An Apple Story", "The Cosmere", "Dune", "Zebra Tales"]

      alpha_desc = Library.list_shelf_items(user.id, :alpha_desc)

      assert Enum.map(alpha_desc, fn
               {:collection, c} -> c.name
               {:book, b} -> b.title
             end) == ["Zebra Tales", "Dune", "The Cosmere", "An Apple Story"]

      by_author = Library.list_shelf_items(user.id, :author)

      assert Enum.map(by_author, fn
               {:collection, c} -> c.name
               {:book, b} -> b.title
             end) == ["Zebra Tales", "The Cosmere", "Dune", "An Apple Story"]

      # Recently played puts items with listen progress first
      t1 = ~U[2026-01-01 10:00:00Z]
      t2 = ~U[2026-01-02 10:00:00Z]
      {:ok, _} = Library.save_listen_progress(user.id, apple.id, apple_ch.id, 100, false, t1)
      {:ok, _} = Library.save_listen_progress(user.id, wok.id, wok_ch.id, 200, false, t2)

      recent_played = Library.list_shelf_items(user.id, :recent_played)

      assert Enum.take(
               Enum.map(recent_played, fn
                 {:collection, c} -> c.name
                 {:book, b} -> b.title
               end),
               2
             ) == ["The Cosmere", "An Apple Story"]

      # Flattened search finds nested book with full breadcrumb location label
      results = Library.search_shelf_items(user.id, "Way of Kings")
      assert [{:book, found}] = results
      assert found.id == wok.id
      assert found.location_label == "The Cosmere › Stormlight Archive #1"
    end
  end

  defp user_fixture do
    {:ok, user} = Accounts.register_user(%{sub: Ecto.UUID.generate(), name: "Test User"})
    user
  end

  defp book_with_chapter_fixture(title, attrs \\ %{}) do
    {:ok, book} =
      %Book{}
      |> Book.changeset(Map.merge(%{title: title}, Map.new(attrs)))
      |> Repo.insert()

    media_asset = Library.create_media_asset!("books/#{Ecto.UUID.generate()}.mp3")

    {:ok, chapter} =
      %Chapter{}
      |> Chapter.changeset(%{
        title: "Chapter 1",
        position: 0,
        start_ms: 0,
        end_ms: 1_000,
        duration_ms: 1_000,
        book_id: book.id,
        media_asset_id: media_asset.id
      })
      |> Repo.insert()

    {book, chapter}
  end
end

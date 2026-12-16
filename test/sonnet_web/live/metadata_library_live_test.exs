defmodule SonnetWeb.MetadataLibraryLiveTest do
  use SonnetWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Sonnet.Accounts
  alias Sonnet.Library
  alias Sonnet.Library.Book
  alias Sonnet.Library.Chapter
  alias Sonnet.Repo

  describe "LibraryLive unified shelf, continue listening, and sort" do
    test "shows top-level objects, supports continue listening complete & remove, sort, and flattened search",
         %{conn: conn} do
      {conn, user} = log_in_new_user(conn)

      {b_in_col, ch_in_col} = book_with_chapter_fixture("Way of Kings", author: "Sanderson")
      {b_standalone, _} = book_with_chapter_fixture("Project Hail Mary", author: "Andy Weir")

      {:ok, col} = Library.create_collection(%{name: "Stormlight Archive"})
      {:ok, _} = Library.add_book_to_collection(col.id, b_in_col.id, sequence: "1")
      {:ok, _} = Library.save_listen_progress(user.id, b_in_col.id, ch_in_col.id, 500)

      {:ok, view, _html} = live(conn, ~p"/library")

      # Continue Listening surfaces active book even when nested inside a collection
      assert has_element?(view, "#continue-listening")
      assert has_element?(view, "#continue-book-#{b_in_col.id}")

      # Top-level shelf shows collection and standalone book, not the grouped book
      assert has_element?(view, "#shelf-collection-#{col.id}")
      assert has_element?(view, "#shelf-book-#{b_standalone.id}")
      refute has_element?(view, "#shelf-book-#{b_in_col.id}")

      # Remove from Continue Listening clears progress and hides strip
      view |> element("#continue-remove-#{b_in_col.id}") |> render_click()
      refute has_element?(view, "#continue-listening")

      # Sort dropdown updates shelf ordering
      view
      |> form("#library-sort-form", %{"sort" => "alpha_desc"})
      |> render_change()

      assert has_element?(view, "#library-sort-select option[value='alpha_desc'][selected]")

      # Mark entire collection complete & incomplete from shelf card
      view |> element("#complete-collection-#{col.id}") |> render_click()
      assert has_element?(view, "#incomplete-collection-#{col.id}")

      view |> element("#incomplete-collection-#{col.id}") |> render_click()
      assert has_element?(view, "#complete-collection-#{col.id}")

      # Search flattens across levels and finds the book inside the collection
      view
      |> form("#library-search-form", %{"term" => "Way of Kings"})
      |> render_change()

      assert has_element?(view, "#shelf-book-#{b_in_col.id}")
      refute has_element?(view, "#shelf-book-#{b_standalone.id}")
    end

    test "edits extended book metadata on BookLive.Edit", %{conn: conn} do
      {conn, _user} = log_in_new_user(conn)
      book = book_fixture("The Final Empire", author: "Brandon Sanderson")

      {:ok, view, _html} = live(conn, ~p"/library/books/#{book.id}/edit")
      assert has_element?(view, "#edit-book-form")

      {:ok, view, _html} =
        view
        |> form("#edit-book-form", %{
          "book" => %{
            "title" => "The Final Empire",
            "subtitle" => "Mistborn Book One",
            "asin" => "B002V0QCYU",
            "genres" => "Fantasy, Epic"
          }
        })
        |> render_submit()
        |> follow_redirect(conn, ~p"/library")

      updated = Library.get_book!(book.id)
      assert updated.subtitle == "Mistborn Book One"
      assert updated.asin == "B002V0QCYU"
      assert updated.genres == ["Fantasy", "Epic"]
      assert has_element?(view, "#shelf-book-#{book.id}")
    end

    test "editing a book from inside a collection returns directly to that collection", %{
      conn: conn
    } do
      {conn, _user} = log_in_new_user(conn)
      {:ok, col} = Library.create_collection(%{name: "Return Test Collection"})
      {book, _} = book_with_chapter_fixture("Elantris", author: "Brandon Sanderson")
      {:ok, _} = Library.add_book_to_collection(col.id, book.id)

      {:ok, col_view, _html} = live(conn, ~p"/library/collections/#{col.id}")

      {:ok, edit_view, _html} =
        col_view
        |> element("#edit-book-#{book.id}")
        |> render_click()
        |> follow_redirect(conn)

      assert has_element?(edit_view, "#edit-book-form")

      edit_view
      |> form("#edit-book-form", %{"book" => %{"title" => "Elantris (10th Anniversary)"}})
      |> render_submit()

      assert_redirect(edit_view, ~p"/library/collections/#{col.id}")
      assert Library.get_book!(book.id).title == "Elantris (10th Anniversary)"
    end
  end

  describe "CollectionLive.Show & CollectionLive.Form nesting, contents management, and breadcrumbs" do
    test "creates a collection, adds/orders items on edit page, drills down with breadcrumbs, and edits nested collections",
         %{conn: conn} do
      {conn, _user} = log_in_new_user(conn)
      {:ok, mistborn} = Library.create_collection(%{name: "Mistborn Live"})
      {fe, _} = book_with_chapter_fixture("The Final Empire", author: "Brandon Sanderson")
      {warb, _} = book_with_chapter_fixture("Warbreaker", author: "Brandon Sanderson")
      {:ok, _} = Library.add_book_to_collection(mistborn.id, fe.id, sequence: "1")

      {:ok, view, _html} = live(conn, ~p"/library")

      {:ok, new_col_view, _html} =
        view
        |> element("#new-collection-menu-btn")
        |> render_click()
        |> follow_redirect(conn, ~p"/library/collections/new")

      # Creating a new collection redirects directly to its edit page so contents can be added immediately
      {:ok, edit_view, _html} =
        new_col_view
        |> form("#collection-form", %{"collection" => %{"name" => "Cosmere Live"}})
        |> render_submit()
        |> follow_redirect(conn)

      cosmere = Library.list_collections() |> Enum.find(&(&1.name == "Cosmere Live"))
      assert has_element?(edit_view, "#collection-contents-section")

      # Search and add existing collection and book in one click each
      edit_view
      |> form("#add-items-search-form", %{"term" => "Mistborn"})
      |> render_change()

      assert has_element?(edit_view, "#add-option-collection-#{mistborn.id}")
      edit_view |> element("#add-option-collection-#{mistborn.id}") |> render_click()

      edit_view
      |> form("#add-items-search-form", %{"term" => "Warbreaker"})
      |> render_change()

      assert has_element?(edit_view, "#add-option-book-#{warb.id}")
      edit_view |> element("#add-option-book-#{warb.id}") |> render_click()
      assert has_element?(edit_view, "#collection-order-list")

      [item1, item2] = Library.get_collection!(cosmere.id).collection_items

      # Reorder via SortableJS hook event and update sequence inline
      render_hook(edit_view, "reorder_items", %{
        "ids" => [to_string(item2.id), to_string(item1.id)]
      })

      render_blur(element(edit_view, "#item-sequence-#{item2.id}"), %{"value" => "0.5"})

      reloaded = Library.get_collection!(cosmere.id)
      assert Enum.map(reloaded.collection_items, & &1.id) == [item2.id, item1.id]
      assert hd(reloaded.collection_items).sequence == "0.5"

      # Navigate to collection show page and verify clean browsing view
      {:ok, col_view, _html} = live(conn, ~p"/library/collections/#{cosmere.id}")
      assert has_element?(col_view, "#breadcrumb-library")
      assert has_element?(col_view, "#collection-child-#{mistborn.id}")
      assert has_element?(col_view, "#collection-book-#{warb.id}")
      assert has_element?(col_view, "#play-next-btn")

      # Drill into nested collection with breadcrumb trail
      {:ok, child_view, _html} =
        live(conn, ~p"/library/collections/#{mistborn.id}?path=#{cosmere.id}")

      assert has_element?(child_view, "#breadcrumb-library")
      assert has_element?(child_view, "#breadcrumb-collection-#{cosmere.id}")
      assert has_element?(child_view, "#collection-book-#{fe.id}")

      # Open Mistborn Live's edit page and quick-create a nested child collection via search bar
      {:ok, mistborn_edit_view, _html} =
        child_view
        |> element("#edit-collection-btn")
        |> render_click()
        |> follow_redirect(conn)

      mistborn_edit_view
      |> form("#add-items-search-form", %{"term" => "Era 1 Live"})
      |> render_change()

      mistborn_edit_view |> element("#quick-create-child-collection-btn") |> render_click()

      era1 = Library.list_collections() |> Enum.find(&(&1.name == "Era 1 Live"))
      assert has_element?(mistborn_edit_view, "#collection-order-list")

      # Back on Mistborn Live, edit the nested Era 1 card and return straight to Mistborn Live
      {:ok, child_view, _html} =
        live(conn, ~p"/library/collections/#{mistborn.id}?path=#{cosmere.id}")

      assert has_element?(child_view, "#collection-child-#{era1.id}")

      {:ok, edit_child_view, _html} =
        child_view
        |> element("#edit-collection-#{era1.id}")
        |> render_click()
        |> follow_redirect(conn)

      edit_child_view
      |> form("#collection-form", %{"collection" => %{"name" => "Era 1 Updated"}})
      |> render_submit()

      assert_redirect(edit_child_view, ~p"/library/collections/#{mistborn.id}?path=#{cosmere.id}")
      assert Library.get_collection!(era1.id).name == "Era 1 Updated"

      # Custom cover can be cleared back to the mosaic
      {:ok, _} = Library.update_collection(era1.id, %{cover_s3_key: "covers/era1-custom.jpg"})
      {:ok, cover_edit_view, _html} = live(conn, ~p"/library/collections/#{era1.id}/edit")
      assert has_element?(cover_edit_view, "#remove-collection-cover-btn")

      cover_edit_view |> element("#remove-collection-cover-btn") |> render_click()
      refute has_element?(cover_edit_view, "#remove-collection-cover-btn")
      assert Library.get_collection!(era1.id).cover_s3_key == nil
    end

    test "shows Play Next CTA for a collection that only contains sub-collections", %{conn: conn} do
      {conn, user} = log_in_new_user(conn)

      {:ok, parent} = Library.create_collection(%{name: "Nested Only Parent"})
      {:ok, child} = Library.create_collection(%{name: "Nested Only Child"})
      {book1, ch1} = book_with_chapter_fixture("Nested Book One", [])
      {book2, _ch2} = book_with_chapter_fixture("Nested Book Two", [])

      {:ok, _} = Library.add_book_to_collection(child.id, book1.id, sequence: "1")
      {:ok, _} = Library.add_book_to_collection(child.id, book2.id, sequence: "2")
      {:ok, _} = Library.add_collection_to_collection(parent.id, child.id, sequence: "1")
      {:ok, _} = Library.mark_book_complete(user.id, book1.id, ch1.id)

      {:ok, view, _html} = live(conn, ~p"/library/collections/#{parent.id}")

      assert has_element?(view, "#play-next-btn[href='/player/#{book2.id}']", "Nested Book Two")
    end
  end

  defp log_in_new_user(conn) do
    {:ok, user} = Accounts.register_user(%{sub: Ecto.UUID.generate(), name: "Live Test User"})
    token = Accounts.generate_user_session_token(user)

    conn =
      conn
      |> Phoenix.ConnTest.init_test_session(%{})
      |> Plug.Conn.put_session(:user_token, token)

    {conn, user}
  end

  defp book_fixture(title, attrs) do
    {:ok, book} =
      %Book{}
      |> Book.changeset(Map.merge(%{title: title}, Map.new(attrs)))
      |> Repo.insert()

    book
  end

  defp book_with_chapter_fixture(title, attrs) do
    book = book_fixture(title, attrs)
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

defmodule SonnetWeb.MetadataMatchLiveTest do
  use SonnetWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Sonnet.Accounts
  alias Sonnet.Library
  alias Sonnet.Repo

  defp log_in_new_user(conn) do
    {:ok, user} =
      Accounts.register_user(%{
        sub: "meta-user-#{System.unique_integer([:positive])}",
        name: "Metadata Admin",
        groups: []
      })

    token = Accounts.generate_user_session_token(user)

    conn =
      conn
      |> init_test_session(%{})
      |> put_session(:user_token, token)

    {conn, user}
  end

  defp book_fixture(attrs \\ %{}, opts \\ []) do
    unique = System.unique_integer([:positive])

    {:ok, %{book: book}} =
      Library.create_book_with_chapters(
        [%{s3_key: "books/lv-meta-#{unique}.mp3", title: "Chapter 1", duration_ms: 60_000}],
        Map.merge(%{"title" => "Dune", "author" => "Frank Herbert"}, attrs),
        opts
      )

    book
  end

  describe "BookLive.Match" do
    test "navigates from BookLive.Edit, searches candidates, reviews diff, and applies metadata",
         %{conn: conn} do
      {conn, _user} = log_in_new_user(conn)
      book = book_fixture(%{"title" => "Dune", "author" => "Frank Herbert"})
      series_name = "Dune Chronicles #{System.unique_integer([:positive])}"

      Req.Test.stub(Sonnet.Metadata, fn conn ->
        case {conn.host, conn.request_path} do
          {"api.audible.com", "/1.0/catalog/products"} ->
            Req.Test.json(conn, %{
              "products" => [
                %{"asin" => "B002V1OF70"},
                %{"asin" => "B0000547CO"}
              ]
            })

          {"api.audnex.us", "/books/B002V1OF70"} ->
            Req.Test.json(conn, %{
              "asin" => "B002V1OF70",
              "isbn" => "9781427201430",
              "title" => "Dune",
              "subtitle" => "Full Cast Edition",
              "authors" => [%{"name" => "Frank Herbert"}],
              "narrators" => [%{"name" => "Scott Brick"}],
              "summary" => "<p>Set on the desert planet Arrakis.</p>",
              "releaseDate" => "2007-05-01T00:00:00.000Z",
              "publisherName" => "Macmillan Audio",
              "language" => "english",
              "genres" => [%{"name" => "Science Fiction"}],
              "runtimeLengthMin" => 1262,
              "seriesPrimary" => %{"name" => series_name, "position" => "1"}
            })

          {"api.audnex.us", "/books/B0000547CO"} ->
            Req.Test.json(conn, %{
              "asin" => "B0000547CO",
              "title" => "Dune (Abridged)",
              "authors" => [%{"name" => "Frank Herbert"}],
              "narrators" => [%{"name" => "George Guidall"}],
              "runtimeLengthMin" => 360
            })
        end
      end)

      # Open Edit Book and follow Match Metadata link
      {:ok, edit_view, _html} = live(conn, ~p"/library/books/#{book.id}/edit")
      assert has_element?(edit_view, "#match-metadata-link")

      {:ok, match_view, _html} =
        edit_view
        |> element("#match-metadata-link")
        |> render_click()
        |> follow_redirect(conn)

      assert has_element?(match_view, "#metadata-search-form")

      # Submit search
      match_view
      |> form("#metadata-search-form", %{
        "search" => %{
          "title" => "Dune",
          "author" => "Frank Herbert",
          "asin" => "",
          "region" => "us"
        }
      })
      |> render_submit()

      render_async(match_view)

      # Both candidates rendered
      assert has_element?(match_view, "#candidate-B002V1OF70")
      assert has_element?(match_view, "#candidate-B0000547CO")

      # Select first candidate -> opens diff panel
      match_view
      |> element("#candidate-B002V1OF70")
      |> render_click()

      assert has_element?(match_view, "#metadata-diff-panel")
      assert has_element?(match_view, "#diff-checkbox-asin[checked]")
      assert has_element?(match_view, "#diff-checkbox-narrator[checked]")
      assert has_element?(match_view, "#diff-checkbox-series_primary[checked]")

      # Apply selected fields -> redirects back to Edit Book
      match_view
      |> element("#metadata-apply-form")
      |> render_submit()

      assert_redirect(match_view, ~p"/library/books/#{book.id}/edit", 1_000)

      updated = Library.get_book!(book.id) |> Repo.preload(collection_items: :collection)
      assert updated.asin == "B002V1OF70"
      assert updated.subtitle == "Full Cast Edition"
      assert updated.narrator == "Scott Brick"
      assert updated.description == "Set on the desert planet Arrakis."
      assert updated.published_year == 2007
      assert updated.publisher == "Macmillan Audio"
      assert updated.language == "English"
      assert updated.genres == ["Science Fiction"]
      assert [item] = updated.collection_items
      assert item.collection.name == series_name
      assert item.sequence == "1"
    end

    test "direct ASIN search auto-selects single match and preset toggles work", %{conn: conn} do
      {conn, _user} = log_in_new_user(conn)
      book = book_fixture(%{"title" => "Old Local Title", "author" => "Andy Weir"})

      Req.Test.stub(Sonnet.Metadata, fn conn ->
        assert conn.host == "api.audnex.us"
        assert conn.request_path == "/books/B08G9PRS1K"

        Req.Test.json(conn, %{
          "asin" => "B08G9PRS1K",
          "title" => "Project Hail Mary",
          "authors" => [%{"name" => "Andy Weir"}],
          "narrators" => [%{"name" => "Ray Porter"}],
          "releaseDate" => "2021-05-04T00:00:00.000Z"
        })
      end)

      {:ok, view, _html} = live(conn, ~p"/library/books/#{book.id}/match")

      view
      |> form("#metadata-search-form", %{
        "search" => %{"title" => "", "author" => "", "asin" => "B08G9PRS1K", "region" => "us"}
      })
      |> render_submit()

      render_async(view)

      # Single match opens diff directly
      assert has_element?(view, "#metadata-diff-panel")
      refute has_element?(view, "#diff-checkbox-title[checked]")
      assert has_element?(view, "#diff-checkbox-narrator[checked]")

      # Select all checks differing existing title too
      view |> element("#select-all-fields-btn") |> render_click()
      assert has_element?(view, "#diff-checkbox-title[checked]")

      # Clear disables apply
      view |> element("#select-none-fields-btn") |> render_click()
      assert has_element?(view, "#apply-metadata-btn[disabled]")

      # Missing only restores smart defaults
      view |> element("#select-missing-fields-btn") |> render_click()
      refute has_element?(view, "#diff-checkbox-title[checked]")
      assert has_element?(view, "#diff-checkbox-narrator[checked]")
    end

    test "displays error state on provider failure", %{conn: conn} do
      {conn, _user} = log_in_new_user(conn)
      book = book_fixture()

      Req.Test.stub(Sonnet.Metadata, fn conn ->
        Plug.Conn.send_resp(conn, 429, "Rate limited")
      end)

      {:ok, view, _html} = live(conn, ~p"/library/books/#{book.id}/match")

      view
      |> form("#metadata-search-form", %{
        "search" => %{"title" => "Dune", "author" => "", "asin" => "", "region" => "us"}
      })
      |> render_submit()

      render_async(view)

      assert has_element?(view, "#metadata-search-error")
    end
  end

  describe "MetadataLive backfill queue" do
    test "lists books missing metadata, filters, and steps through queue mode", %{conn: conn} do
      {conn, _user} = log_in_new_user(conn)

      complete =
        book_fixture(
          %{
            "title" => "Complete Book",
            "author" => "Author",
            "narrator" => "Narrator",
            "asin" => "B00COMPLET",
            "description" => "Complete",
            "published_year" => 2022
          },
          cover_s3_key: "covers/c.jpg"
        )

      missing_first = book_fixture(%{"title" => "AAA First Missing", "author" => "Author 1"})
      missing_second = book_fixture(%{"title" => "ZZZ Second Missing", "author" => "Author 2"})

      Req.Test.stub(Sonnet.Metadata, fn conn ->
        Req.Test.json(conn, %{
          "asin" => "B00FIRST01",
          "title" => "AAA First Missing",
          "summary" => "Matched description",
          "releaseDate" => "2020-01-01T00:00:00.000Z"
        })
      end)

      {:ok, view, _html} = live(conn, ~p"/library/metadata")

      assert has_element?(view, "#books-#{missing_first.id}")
      assert has_element?(view, "#books-#{missing_second.id}")
      refute has_element?(view, "#books-#{complete.id}")

      # Switch to All Books filter
      view |> element("#metadata-filter-all") |> render_click()
      assert has_element?(view, "#books-#{complete.id}")

      # Filter by search
      view
      |> form("#metadata-queue-search-form", %{"term" => "First Missing"})
      |> render_change()

      assert has_element?(view, "#books-#{missing_first.id}")
      refute has_element?(view, "#books-#{missing_second.id}")

      # Click Match -> enters queue mode with Skip and Apply & Next
      {:ok, match_view, _html} =
        view
        |> element("#metadata-match-#{missing_first.id}")
        |> render_click()
        |> follow_redirect(conn)

      assert has_element?(match_view, "#skip-queue-book-link")

      match_view
      |> form("#metadata-search-form", %{
        "search" => %{"title" => "", "author" => "", "asin" => "B00FIRST01", "region" => "us"}
      })
      |> render_submit()

      render_async(match_view)

      assert has_element?(match_view, "#apply-and-return-btn")

      match_view
      |> element("#metadata-apply-form")
      |> render_submit()

      expected_next_path =
        ~p"/library/books/#{missing_second.id}/match?#{%{return_to: ~p"/library/metadata", queue: "1"}}"

      assert_redirect(match_view, expected_next_path, 1_000)
    end
  end
end

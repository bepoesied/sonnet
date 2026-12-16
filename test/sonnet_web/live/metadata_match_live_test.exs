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
    test "waits for manual search, lists release candidates, and applies metadata in one click",
         %{
           conn: conn
         } do
      {conn, _user} = log_in_new_user(conn)
      book = book_fixture(%{"title" => "Dune", "author" => "Frank Herbert"})
      series_name = "Dune Match Series #{System.unique_integer([:positive])}"

      Req.Test.stub(Sonnet.Metadata, fn conn ->
        case {conn.method, conn.request_path} do
          {"POST", "/api/search"} ->
            Req.Test.json(conn, [%{"id" => "bookDune1"}])

          {"GET", "/api/books/bookDune1"} ->
            Req.Test.json(conn, %{
              "id" => "bookDune1",
              "title" => "Dune",
              "description" => "Set on the desert planet Arrakis.",
              "originalLanguage" => %{"name" => "English"},
              "genres" => [%{"title" => "Science Fiction"}],
              "people" => [
                %{"person" => %{"name" => "Frank Herbert"}, "role" => %{"name" => "Author"}}
              ],
              "series" => [
                %{
                  "ordinal" => "1",
                  "position" => %{"label" => "1", "sortKey" => 1},
                  "series" => %{"title" => series_name, "bookCount" => 6}
                }
              ],
              "releases" => [
                %{
                  "id" => "relFullCast",
                  "title" => "Dune",
                  "subtitle" => "Full Cast Edition",
                  "disambiguation" => "unabridged",
                  "duration" => "21:02:00",
                  "isbn" => "9781427201430",
                  "language" => %{"name" => "English"},
                  "releaseDate" => "2007-05-01T00:00:00Z",
                  "people" => [
                    %{"person" => %{"name" => "Scott Brick"}, "role" => %{"name" => "Narrator"}}
                  ],
                  "publishers" => [%{"name" => "Macmillan Audio"}]
                },
                %{
                  "id" => "relAbridged",
                  "title" => "Dune (Abridged)",
                  "duration" => "06:00:00",
                  "people" => [
                    %{
                      "person" => %{"name" => "George Guidall"},
                      "role" => %{"name" => "Narrator"}
                    }
                  ]
                }
              ]
            })

          {"GET", "/api/releases/relFullCast"} ->
            Req.Test.json(conn, %{
              "id" => "relFullCast",
              "external" => [
                %{"category" => %{"title" => "Audible"}, "itemId" => "B002V1OF70"}
              ]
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

      # Does NOT auto-search on mount
      assert has_element?(match_view, "#metadata-search-form")
      refute has_element?(match_view, "#metadata-candidates")
      refute has_element?(match_view, "#metadata-search-loading")

      # Clicking Search runs lookup
      match_view
      |> element("#metadata-search-form")
      |> render_submit()

      render_async(match_view)
      assert has_element?(match_view, "#candidate-relFullCast")
      assert has_element?(match_view, "#candidate-relAbridged")

      # Clicking candidate immediately applies metadata and returns to Edit Book
      match_view
      |> element("#candidate-relFullCast")
      |> render_click()

      assert_redirect(match_view, ~p"/library/books/#{book.id}/edit", 1_000)

      updated = Library.get_book!(book.id) |> Repo.preload(collection_items: :collection)
      assert updated.asin == "B002V1OF70"
      assert updated.isbn == "9781427201430"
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

    test "supports direct ASIN search and applies clicked match", %{conn: conn} do
      {conn, _user} = log_in_new_user(conn)
      book = book_fixture(%{"title" => "Old Local Title", "author" => "Andy Weir"})

      Req.Test.stub(Sonnet.Metadata, fn conn ->
        assert conn.host == "api.audiobookdb.org"
        assert conn.request_path == "/api/audiobooks/external/audible/B08G9PRS1K"

        Req.Test.json(conn, %{
          "id" => "bookPHM",
          "title" => "Project Hail Mary",
          "matchedReleaseId" => "relPHM",
          "people" => [
            %{"person" => %{"name" => "Andy Weir"}, "role" => %{"name" => "Author"}}
          ],
          "releases" => [
            %{
              "id" => "relPHM",
              "title" => "Project Hail Mary",
              "releaseDate" => "2021-05-04T00:00:00Z",
              "people" => [
                %{"person" => %{"name" => "Ray Porter"}, "role" => %{"name" => "Narrator"}}
              ]
            }
          ]
        })
      end)

      {:ok, view, _html} = live(conn, ~p"/library/books/#{book.id}/match")

      view
      |> form("#metadata-search-form", %{
        "search" => %{"title" => "", "author" => "", "asin" => "B08G9PRS1K"}
      })
      |> render_submit()

      render_async(view)
      assert has_element?(view, "#candidate-relPHM")

      view |> element("#candidate-relPHM") |> render_click()
      assert_redirect(view, ~p"/library/books/#{book.id}/edit", 1_000)

      updated = Library.get_book!(book.id)
      assert updated.title == "Project Hail Mary"
      assert updated.narrator == "Ray Porter"
      assert updated.asin == "B08G9PRS1K"
      assert updated.published_year == 2021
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
        "search" => %{"title" => "Dune", "author" => "", "asin" => ""}
      })
      |> render_submit()

      render_async(view)

      assert has_element?(view, "#metadata-search-error")
    end
  end
end

defmodule SonnetWeb.API.CollectionControllerTest do
  use SonnetWeb.ConnCase, async: true

  alias Sonnet.Accounts
  alias Sonnet.Library
  alias Sonnet.Library.Book
  alias Sonnet.Library.Chapter
  alias Sonnet.Repo

  describe "authentication" do
    test "returns 401 for unauthenticated collections endpoints", %{conn: conn} do
      for path <- ["/api/collections", "/api/collections/1"] do
        resp_conn =
          conn
          |> put_req_header("accept", "application/json")
          |> get(path)

        assert json_response(resp_conn, 401) == %{"error" => "Unauthorized"}
      end
    end
  end

  describe "/api/collections" do
    test "lists collections and shows nested collections and books with completion counts", %{
      conn: conn
    } do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)

      {:ok, cosmere} = Library.create_collection(%{name: "Cosmere API"})
      {:ok, mistborn} = Library.create_collection(%{name: "Mistborn API"})
      {fe, _} = book_with_chapter_fixture("Final Empire", cover_s3_key: "covers/fe.jpg")
      {elantris, c_e} = book_with_chapter_fixture("Elantris", cover_s3_key: "covers/elantris.jpg")

      {:ok, _} = Library.add_book_to_collection(mistborn.id, fe.id, sequence: "1")
      {:ok, _} = Library.mark_book_complete(user.id, elantris.id, c_e.id)
      {:ok, _} = Library.add_collection_to_collection(cosmere.id, mistborn.id, sequence: "1")
      {:ok, _} = Library.add_book_to_collection(cosmere.id, elantris.id, sequence: "2")

      index_conn = conn |> authenticated_conn(token) |> get(~p"/api/collections")
      summaries = json_response(index_conn, 200)
      cosmere_summary = Enum.find(summaries, &(&1["id"] == cosmere.id))

      assert cosmere_summary["item_count"] == 2
      assert cosmere_summary["book_count"] == 2
      assert cosmere_summary["completed_count"] == 1
      assert cosmere_summary["is_completed"] == false
      assert length(cosmere_summary["preview_cover_urls"]) == 2

      show_conn =
        build_conn() |> authenticated_conn(token) |> get(~p"/api/collections/#{cosmere.id}")

      payload = json_response(show_conn, 200)
      assert [first, second] = payload["items"]
      assert first["type"] == "collection"
      assert first["sequence"] == "1"
      assert first["collection"]["name"] == "Mistborn API"
      assert first["collection"]["book_count"] == 1
      assert second["type"] == "book"
      assert second["sequence"] == "2"
      assert second["book"]["title"] == "Elantris"
      assert second["book"]["is_completed"] == true
    end

    test "returns 400 for invalid ID and 404 for missing collection", %{conn: conn} do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)

      bad_conn = conn |> authenticated_conn(token) |> get(~p"/api/collections/nope")
      assert json_response(bad_conn, 400) == %{"error" => "Invalid collection ID"}

      missing_conn = build_conn() |> authenticated_conn(token) |> get(~p"/api/collections/999999")
      assert json_response(missing_conn, 404) == %{"error" => "Collection not found"}
    end
  end

  defp authenticated_conn(conn, token) do
    conn
    |> put_req_header("accept", "application/json")
    |> put_req_header("authorization", "Bearer #{Base.url_encode64(token, padding: false)}")
  end

  defp user_fixture do
    {:ok, user} = Accounts.register_user(%{sub: Ecto.UUID.generate(), name: "Test User"})
    user
  end

  defp book_with_chapter_fixture(title, attrs) do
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

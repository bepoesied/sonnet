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

      for path <- ["/api/collections/1/complete", "/api/collections/1/incomplete"] do
        resp_conn =
          conn
          |> put_req_header("accept", "application/json")
          |> put(path, %{})

        assert json_response(resp_conn, 401) == %{"error" => "Unauthorized"}
      end
    end
  end

  describe "/api/collections" do
    test "lists collections and shows nested collections and books with hierarchy, author, progress, and covers",
         %{
           conn: conn
         } do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)

      {:ok, cosmere} =
        Library.create_collection(%{name: "Cosmere API", cover_s3_key: "covers/cosmere.jpg"})

      {:ok, mistborn} = Library.create_collection(%{name: "Mistborn API"})
      {:ok, empty_col} = Library.create_collection(%{name: "Empty API"})

      {fe, c_fe} =
        book_with_chapter_fixture("Final Empire",
          author: "Brandon Sanderson",
          cover_s3_key: "covers/fe.jpg"
        )

      {elantris, c_e} =
        book_with_chapter_fixture("Elantris",
          author: "Brandon Sanderson",
          cover_s3_key: "covers/elantris.jpg"
        )

      played_fe_at = ~U[2026-02-01 10:00:00Z]
      played_elantris_at = ~U[2026-02-02 15:30:00Z]

      {:ok, _} = Library.add_book_to_collection(mistborn.id, fe.id, sequence: "1")

      {:ok, _} =
        Library.save_listen_progress(user.id, fe.id, c_fe.id, 400, false, played_fe_at)

      {:ok, _} =
        Library.save_listen_progress(user.id, elantris.id, c_e.id, 0, true, played_elantris_at)

      {:ok, _} = Library.add_collection_to_collection(cosmere.id, mistborn.id, sequence: "1")
      {:ok, _} = Library.add_book_to_collection(cosmere.id, elantris.id, sequence: "2")

      index_conn = conn |> authenticated_conn(token) |> get(~p"/api/collections")
      summaries = json_response(index_conn, 200)
      by_id = Map.new(summaries, &{&1["id"], &1})

      cosmere_summary = by_id[cosmere.id]
      assert cosmere_summary["author"] == "Brandon Sanderson"
      assert cosmere_summary["cover_url"] =~ "covers/cosmere.jpg"
      assert length(cosmere_summary["preview_cover_urls"]) == 2
      assert cosmere_summary["parent_collection_ids"] == []
      assert cosmere_summary["is_top_level"] == true
      assert cosmere_summary["item_count"] == 2
      assert cosmere_summary["book_count"] == 2
      assert cosmere_summary["completed_count"] == 1
      assert cosmere_summary["is_completed"] == false
      assert is_binary(cosmere_summary["inserted_at"])
      assert cosmere_summary["last_played_at"] == DateTime.to_iso8601(played_elantris_at)

      mistborn_summary = by_id[mistborn.id]
      assert mistborn_summary["author"] == "Brandon Sanderson"
      assert mistborn_summary["cover_url"] == nil
      assert length(mistborn_summary["preview_cover_urls"]) == 1
      assert mistborn_summary["parent_collection_ids"] == [cosmere.id]
      assert mistborn_summary["is_top_level"] == false
      assert mistborn_summary["last_played_at"] == DateTime.to_iso8601(played_fe_at)

      empty_summary = by_id[empty_col.id]
      assert empty_summary["author"] == nil
      assert empty_summary["cover_url"] == nil
      assert empty_summary["preview_cover_urls"] == []
      assert empty_summary["parent_collection_ids"] == []
      assert empty_summary["is_top_level"] == true
      assert empty_summary["last_played_at"] == nil

      show_conn =
        build_conn() |> authenticated_conn(token) |> get(~p"/api/collections/#{cosmere.id}")

      payload = json_response(show_conn, 200)
      assert payload["next_book_id"] == fe.id
      assert payload["author"] == "Brandon Sanderson"
      assert payload["parent_collection_ids"] == []
      assert payload["is_top_level"] == true
      assert payload["last_played_at"] == DateTime.to_iso8601(played_elantris_at)
      assert [first, second] = payload["items"]
      assert first["type"] == "collection"
      assert first["sequence"] == "1"
      assert first["collection"]["name"] == "Mistborn API"
      assert first["collection"]["cover_url"] == nil
      assert first["collection"]["parent_collection_ids"] == [cosmere.id]
      assert first["collection"]["is_top_level"] == false
      assert first["collection"]["book_count"] == 1
      assert second["type"] == "book"
      assert second["sequence"] == "2"
      assert second["book"]["title"] == "Elantris"
      assert second["book"]["is_completed"] == true
      assert second["book"]["progress_percent"] == 100
      assert second["book"]["last_played_at"] == DateTime.to_iso8601(played_elantris_at)
      assert is_binary(second["book"]["inserted_at"])

      # Child collection detail also exposes book progress_percent & last_played_at
      mistborn_show_conn =
        build_conn() |> authenticated_conn(token) |> get(~p"/api/collections/#{mistborn.id}")

      mistborn_detail = json_response(mistborn_show_conn, 200)
      assert mistborn_detail["next_book_id"] == fe.id
      assert [fe_item] = mistborn_detail["items"]
      assert fe_item["book"]["progress_percent"] == 40
      assert fe_item["book"]["last_played_at"] == DateTime.to_iso8601(played_fe_at)

      # Empty collection has nil next_book_id
      empty_show_conn =
        build_conn() |> authenticated_conn(token) |> get(~p"/api/collections/#{empty_col.id}")

      assert json_response(empty_show_conn, 200)["next_book_id"] == nil
    end

    test "next_book_id falls back to first descendant book when all books are completed", %{
      conn: conn
    } do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)

      {:ok, parent} = Library.create_collection(%{name: "Parent All Done"})
      {:ok, child} = Library.create_collection(%{name: "Child All Done"})
      {b1, ch1} = book_with_chapter_fixture("First Book", [])
      {b2, ch2} = book_with_chapter_fixture("Second Book", [])

      {:ok, _} = Library.add_book_to_collection(child.id, b1.id, sequence: "1")
      {:ok, _} = Library.add_collection_to_collection(parent.id, child.id, sequence: "1")
      {:ok, _} = Library.add_book_to_collection(parent.id, b2.id, sequence: "2")
      {:ok, _} = Library.mark_book_complete(user.id, b1.id, ch1.id)
      {:ok, _} = Library.mark_book_complete(user.id, b2.id, ch2.id)

      show_conn = conn |> authenticated_conn(token) |> get(~p"/api/collections/#{parent.id}")
      payload = json_response(show_conn, 200)
      assert payload["is_completed"] == true
      assert payload["next_book_id"] == b1.id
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

  describe "PUT /api/collections/:id/complete and /incomplete" do
    test "marks all descendant books complete and incomplete for the authenticated user", %{
      conn: conn
    } do
      user = user_fixture()
      other_user = user_fixture()
      token = Accounts.generate_user_session_token(user)

      {:ok, parent} = Library.create_collection(%{name: "Parent Complete"})
      {:ok, child} = Library.create_collection(%{name: "Child Complete"})
      {b1, _} = book_with_chapter_fixture("Nested Book 1", [])
      {b2, _} = book_with_chapter_fixture("Direct Book 2", [])

      {:ok, _} = Library.add_book_to_collection(child.id, b1.id)
      {:ok, _} = Library.add_collection_to_collection(parent.id, child.id)
      {:ok, _} = Library.add_book_to_collection(parent.id, b2.id)

      complete_conn =
        conn
        |> authenticated_conn(token)
        |> put(~p"/api/collections/#{parent.id}/complete", %{})

      assert response(complete_conn, 204) == ""

      reloaded = Library.get_collection!(parent.id, user.id)
      assert reloaded.completed_count == 2
      assert reloaded.is_completed == true

      other_reloaded = Library.get_collection!(parent.id, other_user.id)
      assert other_reloaded.completed_count == 0
      assert other_reloaded.is_completed == false

      incomplete_conn =
        build_conn()
        |> authenticated_conn(token)
        |> put(~p"/api/collections/#{parent.id}/incomplete", %{})

      assert response(incomplete_conn, 204) == ""

      reloaded_after = Library.get_collection!(parent.id, user.id)
      assert reloaded_after.completed_count == 0
      assert reloaded_after.is_completed == false
    end

    test "returns 204 for empty collections and 400/404 for invalid or missing IDs", %{conn: conn} do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)
      {:ok, empty_col} = Library.create_collection(%{name: "Empty Complete"})

      assert response(
               conn
               |> authenticated_conn(token)
               |> put(~p"/api/collections/#{empty_col.id}/complete", %{}),
               204
             ) == ""

      assert response(
               build_conn()
               |> authenticated_conn(token)
               |> put(~p"/api/collections/#{empty_col.id}/incomplete", %{}),
               204
             ) == ""

      for suffix <- ["complete", "incomplete"] do
        bad_conn =
          build_conn()
          |> authenticated_conn(token)
          |> put("/api/collections/nope/#{suffix}", %{})

        assert json_response(bad_conn, 400) == %{"error" => "Invalid collection ID"}

        missing_conn =
          build_conn()
          |> authenticated_conn(token)
          |> put("/api/collections/999999/#{suffix}", %{})

        assert json_response(missing_conn, 404) == %{"error" => "Collection not found"}
      end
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

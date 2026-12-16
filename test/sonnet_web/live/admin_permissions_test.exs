defmodule SonnetWeb.AdminPermissionsTest do
  use SonnetWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Sonnet.Accounts
  alias Sonnet.Accounts.Scope
  alias Sonnet.Library
  alias SonnetWeb.AuthController
  alias SonnetWeb.UserAuth

  setup do
    prev_admin_groups = Application.get_env(:sonnet, :admin_groups)

    on_exit(fn ->
      if is_nil(prev_admin_groups) do
        Application.delete_env(:sonnet, :admin_groups)
      else
        Application.put_env(:sonnet, :admin_groups, prev_admin_groups)
      end
    end)

    :ok
  end

  defp log_in_user(conn, attrs) do
    defaults = %{
      sub: "user-#{System.unique_integer([:positive])}",
      name: "Test User",
      groups: []
    }

    {:ok, user} = Accounts.register_user(Map.merge(defaults, attrs))
    token = Accounts.generate_user_session_token(user)

    conn =
      conn
      |> init_test_session(%{})
      |> put_session(:user_token, token)

    {conn, user, token}
  end

  defp insert_book!(attrs \\ %{}) do
    unique = System.unique_integer([:positive])

    {:ok, %{book: book}} =
      Library.create_book_with_chapters(
        [%{s3_key: "books/test-#{unique}.mp3", title: "Chapter 1", duration_ms: 1_000}],
        Map.merge(%{"title" => "Dune", "author" => "Frank Herbert"}, attrs)
      )

    book
  end

  defp test_socket do
    %Phoenix.LiveView.Socket{
      endpoint: SonnetWeb.Endpoint,
      assigns: %{__changed__: %{}, flash: %{}}
    }
  end

  describe "when SONNET_ADMIN_GROUPS is unset" do
    setup do
      Application.put_env(:sonnet, :admin_groups, [])
      :ok
    end

    test "allows any authenticated user to manage library, upload, and pass admin guards", %{
      conn: conn
    } do
      book = insert_book!()
      {conn, user, token} = log_in_user(conn, %{groups: []})

      {:ok, view, _html} = live(conn, ~p"/library")

      assert AuthController.scopes() == ["openid", "profile"]
      assert has_element?(view, "#upload-book-link")
      assert has_element?(view, "#metadata-backfill-link")
      assert has_element?(view, "#edit-book-#{book.id}")
      assert has_element?(view, "#delete-book-#{book.id}")

      {:ok, _single_view, _html} = live(conn, ~p"/upload")
      {:ok, _multi_view, _html} = live(conn, ~p"/upload/chapters")
      {:ok, _bulk_view, _html} = live(conn, ~p"/upload/s3")

      guarded_conn =
        conn
        |> fetch_flash()
        |> assign(:current_scope, Scope.for_user(user))
        |> UserAuth.require_admin_user([])

      refute guarded_conn.halted

      assert {:cont, _socket} =
               UserAuth.on_mount(
                 :require_admin,
                 %{},
                 %{"user_token" => token},
                 test_socket()
               )
    end
  end

  describe "when SONNET_ADMIN_GROUPS is configured" do
    setup do
      Application.put_env(:sonnet, :admin_groups, ["sonnet-admins"])
      :ok
    end

    test "hides upload/edit/delete controls and blocks mutations for non-admins", %{conn: conn} do
      book = insert_book!()
      {conn, user, token} = log_in_user(conn, %{groups: ["listeners"]})

      {:ok, view, _html} = live(conn, ~p"/library")

      assert AuthController.scopes() == ["openid", "profile", "groups"]
      refute has_element?(view, "#upload-book-link")
      refute has_element?(view, "#metadata-backfill-link")
      refute has_element?(view, "#edit-book-#{book.id}")
      refute has_element?(view, "#delete-book-#{book.id}")

      assert {:error, {:redirect, %{to: "/library"}}} =
               live(conn, ~p"/library/books/#{book.id}/edit")

      assert {:error, {:redirect, %{to: "/library"}}} =
               live(conn, ~p"/library/books/#{book.id}/match")

      assert {:error, {:redirect, %{to: "/library"}}} =
               live(conn, ~p"/library/metadata")

      assert {:error, {:redirect, %{to: "/library"}}} =
               live(conn, ~p"/library/collections/new")

      render_hook(view, "delete_book", %{"id" => to_string(book.id)})
      assert Library.get_book(book.id) != nil

      for path <- [
            ~p"/library/books/#{book.id}/edit",
            ~p"/library/books/#{book.id}/match",
            ~p"/library/metadata",
            ~p"/library/collections/new",
            ~p"/upload",
            ~p"/upload/chapters",
            ~p"/upload/s3",
            ~p"/oban"
          ] do
        resp_conn = get(conn, path)
        assert redirected_to(resp_conn) == ~p"/library"
      end

      assert {:error, {:redirect, %{to: "/library"}}} = live(conn, ~p"/upload")
      assert {:error, {:redirect, %{to: "/library"}}} = live(conn, ~p"/upload/chapters")
      assert {:error, {:redirect, %{to: "/library"}}} = live(conn, ~p"/upload/s3")

      guarded_conn =
        conn
        |> fetch_flash()
        |> assign(:current_scope, Scope.for_user(user))
        |> UserAuth.require_admin_user([])

      assert guarded_conn.halted
      assert redirected_to(guarded_conn) == ~p"/library"

      assert {:halt, _socket} =
               UserAuth.on_mount(
                 :require_admin,
                 %{},
                 %{"user_token" => token},
                 test_socket()
               )
    end

    test "allows admin users to upload, edit, delete, and pass admin guards", %{conn: conn} do
      book = insert_book!()
      {conn, user, token} = log_in_user(conn, %{groups: ["listeners", "sonnet-admins"]})

      {:ok, view, _html} = live(conn, ~p"/library")

      assert AuthController.scopes() == ["openid", "profile", "groups"]
      assert has_element?(view, "#upload-book-link")
      assert has_element?(view, "#metadata-backfill-link")
      assert has_element?(view, "#edit-book-#{book.id}")
      assert has_element?(view, "#delete-book-#{book.id}")

      {:ok, edit_view, _html} = live(conn, ~p"/library/books/#{book.id}/edit")
      assert has_element?(edit_view, "#edit-book-form")

      {:ok, match_view, _html} = live(conn, ~p"/library/books/#{book.id}/match")
      assert has_element?(match_view, "#metadata-search-form")

      {:ok, meta_view, _html} = live(conn, ~p"/library/metadata")
      assert has_element?(meta_view, "#metadata-queue-list")

      edit_view
      |> form("#edit-book-form", book: %{title: "Dune Messiah"})
      |> render_submit()

      assert_redirect(edit_view, ~p"/library")
      assert Library.get_book(book.id).title == "Dune Messiah"

      view
      |> element("#delete-book-#{book.id}")
      |> render_click()

      assert Library.get_book(book.id) == nil

      {:ok, _single_view, _html} = live(conn, ~p"/upload")
      {:ok, _multi_view, _html} = live(conn, ~p"/upload/chapters")
      {:ok, _bulk_view, _html} = live(conn, ~p"/upload/s3")

      guarded_conn =
        conn
        |> fetch_flash()
        |> assign(:current_scope, Scope.for_user(user))
        |> UserAuth.require_admin_user([])

      refute guarded_conn.halted

      assert {:cont, _socket} =
               UserAuth.on_mount(
                 :require_admin,
                 %{},
                 %{"user_token" => token},
                 test_socket()
               )
    end
  end
end

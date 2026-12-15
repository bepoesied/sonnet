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
      assert has_element?(view, "#edit-book-#{book.id}")
      assert has_element?(view, "#delete-book-#{book.id}")

      {:ok, _ingest_view, _html} = live(conn, ~p"/ingest")
      {:ok, _multi_view, _html} = live(conn, ~p"/multi-ingest")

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
      refute has_element?(view, "#edit-book-#{book.id}")
      refute has_element?(view, "#delete-book-#{book.id}")

      # Direct navigation to edit route redirects back to /library
      assert {:error, {:live_redirect, %{to: "/library", flash: %{"error" => _}}}} =
               live(conn, ~p"/library/books/#{book.id}/edit")

      # Live patching to edit route does not open the edit modal
      render_patch(view, ~p"/library/books/#{book.id}/edit")
      refute has_element?(view, "#edit-book-modal")
      assert_patched(view, ~p"/library")

      # Forged delete event is rejected server-side
      render_hook(view, "delete_book", %{"id" => to_string(book.id)})
      assert Library.get_book(book.id) != nil

      # Upload and Oban routes redirect non-admins back to /library
      for path <- [~p"/ingest", ~p"/multi-ingest", ~p"/oban"] do
        resp_conn = get(conn, path)
        assert redirected_to(resp_conn) == ~p"/library"
      end

      assert {:error, {:redirect, %{to: "/library"}}} = live(conn, ~p"/ingest")
      assert {:error, {:redirect, %{to: "/library"}}} = live(conn, ~p"/multi-ingest")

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
      assert has_element?(view, "#edit-book-#{book.id}")
      assert has_element?(view, "#delete-book-#{book.id}")

      # Admin can open edit modal and update book
      {:ok, edit_view, _html} = live(conn, ~p"/library/books/#{book.id}/edit")
      assert has_element?(edit_view, "#edit-book-modal")

      edit_view
      |> form("#edit-book-form", book: %{title: "Dune Messiah"})
      |> render_submit()

      assert_patched(edit_view, ~p"/library")
      assert Library.get_book(book.id).title == "Dune Messiah"

      # Admin can delete book
      view
      |> element("#delete-book-#{book.id}")
      |> render_click()

      assert Library.get_book(book.id) == nil

      # Admin can access upload pages and pass Oban's admin plug + on_mount hook
      {:ok, _ingest_view, _html} = live(conn, ~p"/ingest")
      {:ok, _multi_view, _html} = live(conn, ~p"/multi-ingest")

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

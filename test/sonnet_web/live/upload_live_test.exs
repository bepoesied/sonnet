defmodule SonnetWeb.UploadLiveTest do
  use SonnetWeb.ConnCase, async: false
  use Oban.Testing, repo: Sonnet.Repo

  import Phoenix.LiveViewTest

  alias Sonnet.Accounts
  alias Sonnet.Workers.Ingester
  alias Sonnet.Workers.MultiIngester

  setup do
    prev_admin_groups = Application.get_env(:sonnet, :admin_groups)
    Application.put_env(:sonnet, :admin_groups, [])

    on_exit(fn ->
      if is_nil(prev_admin_groups) do
        Application.delete_env(:sonnet, :admin_groups)
      else
        Application.put_env(:sonnet, :admin_groups, prev_admin_groups)
      end
    end)

    :ok
  end

  defp log_in_admin(conn) do
    {:ok, user} =
      Accounts.register_user(%{
        sub: "upload-admin-#{System.unique_integer([:positive])}",
        name: "Admin",
        groups: []
      })

    token = Accounts.generate_user_session_token(user)

    conn
    |> init_test_session(%{})
    |> put_session(:user_token, token)
  end

  describe "tabbed routing and shared metadata" do
    test "patches cleanly between single, multi, and bulk tabs while preserving metadata", %{
      conn: conn
    } do
      conn = log_in_admin(conn)
      {:ok, view, _html} = live(conn, ~p"/upload")

      assert has_element?(view, "#upload-mode-tabs")
      assert has_element?(view, "#single-upload-form")
      assert has_element?(view, "#tab-single-upload.tab-active")

      view
      |> form("#single-upload-form", book: %{title: "Dune", author: "Frank Herbert"})
      |> render_change()

      view |> element("#tab-multi-upload") |> render_click()
      assert_patched(view, ~p"/upload/chapters")
      assert has_element?(view, "#multi-upload-form")
      assert has_element?(view, "#tab-multi-upload.tab-active")
      assert has_element?(view, "#multi-upload-form input[name='book[title]'][value='Dune']")

      assert has_element?(
               view,
               "#multi-upload-form input[name='book[author]'][value='Frank Herbert']"
             )

      view |> element("#tab-bulk-upload") |> render_click()
      assert_patched(view, ~p"/upload/s3")
      assert has_element?(view, "#bulk-upload-form")
      assert has_element?(view, "#tab-bulk-upload.tab-active")

      view |> element("#tab-single-upload") |> render_click()
      assert_patched(view, ~p"/upload")
      assert has_element?(view, "#single-upload-form input[name='book[title]'][value='Dune']")
    end
  end

  describe "single file upload" do
    test "shows validation errors for unsupported files and allows canceling", %{conn: conn} do
      conn = log_in_admin(conn)
      {:ok, view, _html} = live(conn, ~p"/upload")

      assert has_element?(view, "#single-upload-submit[disabled]")

      upload =
        file_input(view, "#single-upload-form", :single_audio, [
          %{
            name: "chapter1.mp3",
            content: "fake-audio",
            type: "audio/mpeg"
          }
        ])

      assert {:error, [[_ref, :not_accepted]]} = render_upload(upload, "chapter1.mp3")
      assert has_element?(view, "#single-upload-entries")
      assert has_element?(view, "#single-upload-submit[disabled]")

      view |> element("[id^='cancel-upload-']") |> render_click()
      refute has_element?(view, "#single-upload-entries")
    end

    test "enqueues single file ingestion and resets metadata form", %{conn: conn} do
      conn = log_in_admin(conn)
      {:ok, view, _html} = live(conn, ~p"/upload")

      upload =
        file_input(view, "#single-upload-form", :single_audio, [
          %{
            name: "Dune.m4b",
            content: "fake-m4b-data",
            type: "audio/mp4"
          }
        ])

      assert render_upload(upload, "Dune.m4b") =~ "Dune.m4b"
      refute has_element?(view, "#single-upload-submit[disabled]")

      view
      |> form("#single-upload-form", book: %{title: "Dune", author: "Frank Herbert"})
      |> render_submit()

      assert_enqueued(
        worker: Ingester,
        queue: :ingestion,
        args: %{
          "original_filename" => "Dune.m4b",
          "book_metadata" => %{
            "title" => "Dune",
            "author" => "Frank Herbert",
            "narrator" => "",
            "description" => ""
          },
          "delete_source_on_failure" => true
        }
      )

      assert has_element?(view, "#single-upload-form input[name='book[title]'][value='']")
    end
  end

  describe "multi-file upload" do
    test "displays files in natural order, supports clearing, and enqueues multi ingestion", %{
      conn: conn
    } do
      conn = log_in_admin(conn)
      {:ok, view, _html} = live(conn, ~p"/upload/chapters")

      upload =
        file_input(view, "#multi-upload-form", :multi_audio, [
          %{name: "Chapter 10.mp3", content: "ch10", type: "audio/mpeg"},
          %{name: "Chapter 2.mp3", content: "ch2", type: "audio/mpeg"}
        ])

      render_upload(upload, "Chapter 10.mp3")
      html = render_upload(upload, "Chapter 2.mp3")

      assert has_element?(view, "#multi-upload-entries")

      {ch2_pos, _} = :binary.match(html, "Chapter 2.mp3")
      {ch10_pos, _} = :binary.match(html, "Chapter 10.mp3")
      assert ch2_pos < ch10_pos

      view |> element("#multi-upload-entries-clear") |> render_click()
      refute has_element?(view, "#multi-upload-entries")

      upload2 =
        file_input(view, "#multi-upload-form", :multi_audio, [
          %{name: "01.mp3", content: "ch1", type: "audio/mpeg"},
          %{name: "02.mp3", content: "ch2", type: "audio/mpeg"}
        ])

      render_upload(upload2, "01.mp3")
      render_upload(upload2, "02.mp3")

      view
      |> form("#multi-upload-form", book: %{title: "Hyperion"})
      |> render_submit()

      assert_enqueued(
        worker: MultiIngester,
        queue: :ingestion,
        args: %{
          "original_filenames" => ["01.mp3", "02.mp3"],
          "book_metadata" => %{
            "title" => "Hyperion",
            "author" => "",
            "narrator" => "",
            "description" => ""
          },
          "delete_source_on_failure" => true
        }
      )

      assert has_element?(view, "#multi-upload-form input[name='book[title]'][value='']")
    end
  end

  describe "bulk S3 import" do
    test "enables submit when keys are present and enqueues deduplicated jobs", %{conn: conn} do
      conn = log_in_admin(conn)
      {:ok, view, _html} = live(conn, ~p"/upload/s3")

      assert has_element?(view, "#bulk-upload-submit[disabled]")

      view
      |> form("#bulk-upload-form",
        bulk: %{keys: "incoming/book1.m4b\nincoming/book2.m4b\nincoming/book1.m4b"}
      )
      |> render_change()

      refute has_element?(view, "#bulk-upload-submit[disabled]")

      view
      |> form("#bulk-upload-form",
        bulk: %{keys: "incoming/book1.m4b\nincoming/book2.m4b\nincoming/book1.m4b"}
      )
      |> render_submit()

      assert_enqueued(
        worker: Ingester,
        queue: :ingestion,
        args: %{"s3_key" => "incoming/book1.m4b", "delete_source_on_failure" => false}
      )

      assert_enqueued(
        worker: Ingester,
        queue: :ingestion,
        args: %{"s3_key" => "incoming/book2.m4b", "delete_source_on_failure" => false}
      )

      assert has_element?(view, "#bulk-upload-submit[disabled]")
    end
  end
end

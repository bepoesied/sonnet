defmodule Sonnet.MetadataTest do
  use Sonnet.DataCase, async: true

  alias Sonnet.Library
  alias Sonnet.Metadata
  alias Sonnet.Metadata.AudibleClient
  alias Sonnet.Metadata.AudnexusClient
  alias Sonnet.Metadata.Result

  defp book_fixture(attrs \\ %{}, opts \\ []) do
    unique = System.unique_integer([:positive])

    {:ok, %{book: book}} =
      Library.create_book_with_chapters(
        [%{s3_key: "books/meta-#{unique}.mp3", title: "Chapter 1", duration_ms: 60_000}],
        Map.merge(%{"title" => "The Way of Kings"}, attrs),
        opts
      )

    book
  end

  defp audnexus_payload(overrides \\ %{}) do
    Map.merge(
      %{
        "asin" => "B003ZWFO7E",
        "isbn" => "9781427209986",
        "title" => "The Way of Kings",
        "subtitle" => "Book One of the Stormlight Archive",
        "authors" => [%{"name" => "Brandon Sanderson"}],
        "narrators" => [%{"name" => "Kate Reading"}, %{"name" => "Michael Kramer"}],
        "summary" =>
          "<p>Roshar is a world of stone and storms.</p><p>Speak again the ancient oaths &amp; rise.</p>",
        "releaseDate" => "2010-08-31T00:00:00.000Z",
        "publisherName" => "Macmillan Audio",
        "language" => "english",
        "genres" => [
          %{"name" => "Science Fiction & Fantasy", "type" => "genre"},
          %{"name" => "Epic Fantasy", "type" => "tag"}
        ],
        "image" => "https://m.media-amazon.com/images/I/way-of-kings.jpg",
        "runtimeLengthMin" => 2730,
        "seriesPrimary" => %{"name" => "The Stormlight Archive", "position" => "1"},
        "seriesSecondary" => %{"name" => "The Cosmere", "position" => nil}
      },
      overrides
    )
  end

  describe "AudibleClient.search/2" do
    test "searches the regional catalog host and returns deduplicated ASINs in order" do
      Req.Test.expect(Sonnet.Metadata, fn conn ->
        assert conn.host == "api.audible.co.uk"
        assert conn.request_path == "/1.0/catalog/products"
        assert conn.query_params["title"] == "Way of Kings"
        assert conn.query_params["author"] == "Sanderson"
        assert conn.query_params["products_sort_by"] == "Relevance"

        Req.Test.json(conn, %{
          "products" => [
            %{"asin" => "B003ZWFO7E"},
            %{"asin" => "B003ZWFO7E"},
            %{"asin" => "B004X12345"}
          ]
        })
      end)

      assert {:ok, ["B003ZWFO7E", "B004X12345"]} =
               AudibleClient.search(%{title: "Way of Kings", author: "Sanderson", region: "uk"})
    end

    test "returns empty list without hitting network for blank query" do
      assert {:ok, []} = AudibleClient.search(%{title: "   ", author: ""})
    end

    test "maps rate limiting and HTTP errors" do
      Req.Test.expect(Sonnet.Metadata, fn conn ->
        Plug.Conn.send_resp(conn, 429, "Too Many Requests")
      end)

      assert {:error, :rate_limited} = AudibleClient.search(%{title: "Dune"})

      Req.Test.expect(Sonnet.Metadata, fn conn ->
        Plug.Conn.send_resp(conn, 503, "Unavailable")
      end)

      assert {:error, {:http_error, 503}} = AudibleClient.search(%{title: "Dune"})
    end
  end

  describe "AudnexusClient.fetch_book/2" do
    test "normalizes ASIN, parses fields, and strips HTML from summary" do
      Req.Test.expect(Sonnet.Metadata, fn conn ->
        assert conn.host == "api.audnex.us"
        assert conn.request_path == "/books/B003ZWFO7E"
        assert conn.query_params["region"] == "us"

        Req.Test.json(conn, audnexus_payload())
      end)

      assert {:ok, %Result{} = result} = AudnexusClient.fetch_book("  b003zwfo7e ")
      assert result.asin == "B003ZWFO7E"
      assert result.isbn == "9781427209986"
      assert result.title == "The Way of Kings"
      assert result.subtitle == "Book One of the Stormlight Archive"
      assert Result.author(result) == "Brandon Sanderson"
      assert Result.narrator(result) == "Kate Reading, Michael Kramer"

      assert result.description ==
               "Roshar is a world of stone and storms.\n\nSpeak again the ancient oaths & rise."

      assert result.published_year == 2010
      assert result.publisher == "Macmillan Audio"
      assert result.language == "English"
      assert result.genres == ["Science Fiction & Fantasy", "Epic Fantasy"]
      assert result.cover_url == "https://m.media-amazon.com/images/I/way-of-kings.jpg"
      assert result.runtime_length_min == 2730
      assert result.series_primary == %{name: "The Stormlight Archive", position: "1"}
      assert result.series_secondary == %{name: "The Cosmere", position: nil}
    end

    test "rejects invalid ASINs and maps 404 to :not_found" do
      assert {:error, :invalid_asin} = AudnexusClient.fetch_book("not an asin!")
      assert {:error, :invalid_asin} = AudnexusClient.fetch_book("")

      Req.Test.expect(Sonnet.Metadata, fn conn ->
        Plug.Conn.send_resp(conn, 404, "Not found")
      end)

      assert {:error, :not_found} = AudnexusClient.fetch_book("B000000000")
    end
  end

  describe "Metadata.search/2" do
    test "uses direct Audnexus lookup when ASIN is provided" do
      Req.Test.expect(Sonnet.Metadata, fn conn ->
        assert conn.host == "api.audnex.us"
        assert conn.request_path == "/books/B003ZWFO7E"
        Req.Test.json(conn, audnexus_payload())
      end)

      assert {:ok, [%Result{asin: "B003ZWFO7E"}]} =
               Metadata.search(%{asin: "B003ZWFO7E", title: "Ignored Title"})
    end

    test "returns empty list when ASIN lookup returns 404" do
      Req.Test.expect(Sonnet.Metadata, fn conn ->
        Plug.Conn.send_resp(conn, 404, "Not found")
      end)

      assert {:ok, []} = Metadata.search(%{asin: "B000000000"})
    end

    test "searches Audible and hydrates results concurrently via Audnexus preserving order" do
      Req.Test.stub(Sonnet.Metadata, fn conn ->
        case {conn.host, conn.request_path} do
          {"api.audible.com", "/1.0/catalog/products"} ->
            Req.Test.json(conn, %{
              "products" => [
                %{"asin" => "B000000001"},
                %{"asin" => "B000000404"},
                %{"asin" => "B000000002"}
              ]
            })

          {"api.audnex.us", "/books/B000000001"} ->
            Req.Test.json(conn, audnexus_payload(%{"asin" => "B000000001", "title" => "First"}))

          {"api.audnex.us", "/books/B000000404"} ->
            Plug.Conn.send_resp(conn, 404, "Not found")

          {"api.audnex.us", "/books/B000000002"} ->
            Req.Test.json(conn, audnexus_payload(%{"asin" => "B000000002", "title" => "Second"}))
        end
      end)

      assert {:ok, results} = Metadata.search(%{title: "Stormlight"})

      assert Enum.map(results, &{&1.asin, &1.title}) == [
               {"B000000001", "First"},
               {"B000000002", "Second"}
             ]
    end
  end

  describe "Metadata.diff_fields/2 and apply_to_book/4" do
    test "defaults missing fields to selected and preserves unchecked fields on apply" do
      book =
        book_fixture(%{
          "title" => "Way of Kings (Local)",
          "author" => "Brandon Sanderson"
        })

      result = AudnexusClient.parse_result(audnexus_payload(), "B003ZWFO7E", "us")

      rows = Metadata.diff_fields(book, result)
      by_field = Map.new(rows, &{&1.field, &1})

      # Existing differing title is unchecked by default
      assert by_field.title.default_selected? == false
      assert by_field.title.same? == false

      # Matching author is unchecked & flagged same?
      assert by_field.author.default_selected? == false
      assert by_field.author.same? == true

      # Missing fields are checked by default
      assert by_field.cover.default_selected? == true
      assert by_field.narrator.default_selected? == true
      assert by_field.asin.default_selected? == true
      assert by_field.published_year.default_selected? == true
      assert by_field.series_primary.default_selected? == true

      # Secondary collection is optional (unchecked) when primary exists
      assert by_field.series_secondary.default_selected? == false

      # Apply a subset including cover download and primary series collection
      Req.Test.expect(Sonnet.Metadata, fn conn ->
        assert conn.host == "m.media-amazon.com"

        conn
        |> Plug.Conn.put_resp_content_type("image/jpeg")
        |> Plug.Conn.send_resp(200, <<255, 216, 255, 224, 0, 16, "JFIF">>)
      end)

      series_name = "Stormlight Meta #{System.unique_integer([:positive])}"
      result = %{result | series_primary: %{name: series_name, position: "1"}}

      {:ok, updated} =
        Metadata.apply_to_book(
          book,
          result,
          ["narrator", "asin", "published_year", "genres", "cover", "series_primary"],
          cover_uploader: fn _path, filename ->
            assert filename == "cover.jpg"
            "covers/imported-test.jpg"
          end
        )

      # Unselected title stayed untouched
      assert updated.title == "Way of Kings (Local)"
      # Selected fields updated
      assert updated.narrator == "Kate Reading, Michael Kramer"
      assert updated.asin == "B003ZWFO7E"
      assert updated.published_year == 2010
      assert updated.genres == ["Science Fiction & Fantasy", "Epic Fantasy"]
      assert updated.cover_s3_key == "covers/imported-test.jpg"

      # Book attached to newly created collection with sequence "1"
      preloaded = Repo.preload(updated, collection_items: :collection)
      assert [item] = preloaded.collection_items
      assert item.collection.name == series_name
      assert item.sequence == "1"

      # Re-applying series_primary is idempotent (no duplicate constraint error)
      assert {:ok, _} = Metadata.apply_to_book(updated, result, [:series_primary])
    end

    test "returns error when cover download fails" do
      book = book_fixture()
      result = AudnexusClient.parse_result(audnexus_payload(), "B003ZWFO7E", "us")

      Req.Test.expect(Sonnet.Metadata, fn conn ->
        Plug.Conn.send_resp(conn, 404, "Not found")
      end)

      assert {:error, {:cover_download_failed, {:http_error, 404}}} =
               Metadata.apply_to_book(book, result, [:cover])
    end
  end

  describe "backfill queue queries" do
    test "lists only incomplete books by default, supports all & search, and finds next book" do
      complete =
        book_fixture(
          %{
            "title" => "Alpha Complete Book",
            "author" => "Author A",
            "narrator" => "Narrator A",
            "asin" => "B00COMPLET",
            "description" => "Full synopsis",
            "published_year" => 2020
          },
          cover_s3_key: "covers/complete.jpg"
        )

      incomplete_a =
        book_fixture(%{
          "title" => "Beta Missing Book",
          "author" => "Author B"
        })

      incomplete_b =
        book_fixture(%{
          "title" => "Gamma Missing Book",
          "author" => "Author C",
          "asin" => "B00PARTIAL"
        })

      missing_ids = Metadata.list_books_for_metadata(filter: :missing) |> Enum.map(& &1.id)
      assert incomplete_a.id in missing_ids
      assert incomplete_b.id in missing_ids
      refute complete.id in missing_ids

      all_ids = Metadata.list_books_for_metadata(filter: :all) |> Enum.map(& &1.id)
      assert complete.id in all_ids
      assert incomplete_a.id in all_ids

      filtered = Metadata.list_books_for_metadata(filter: :missing, search: "Gamma")
      assert Enum.map(filtered, & &1.id) == [incomplete_b.id]

      assert Metadata.missing_fields(complete) == []
      assert "ASIN" in Metadata.missing_fields(incomplete_a)
      assert "Cover" in Metadata.missing_fields(incomplete_a)

      assert Metadata.next_book_needing_metadata(incomplete_a.id).id == incomplete_b.id
      assert Metadata.next_book_needing_metadata(incomplete_b.id).id == incomplete_a.id
    end
  end
end

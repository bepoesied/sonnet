defmodule Sonnet.MetadataTest do
  use Sonnet.DataCase, async: true

  alias Sonnet.Library
  alias Sonnet.Metadata
  alias Sonnet.Metadata.AudiobookDBClient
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

  defp audiobookdb_book_payload(overrides \\ %{}) do
    Map.merge(
      %{
        "id" => "tWXJnnHnhxBk",
        "title" => "The Way of Kings",
        "subtitle" => "Book One of the Stormlight Archive",
        "copyright" => 2010,
        "description" => "On Roshar, a world of stone and relentless storms.",
        "originalLanguage" => %{"name" => "English"},
        "genres" => [
          %{"title" => "Science Fiction"},
          %{"title" => "Fantasy"}
        ],
        "people" => [
          %{"person" => %{"name" => "Brandon Sanderson"}, "role" => %{"name" => "Author"}}
        ],
        "series" => [
          %{
            "ordinal" => "0",
            "position" => %{"label" => "0", "sortKey" => 0},
            "series" => %{
              "title" => "The Cosmere",
              "bookCount" => 29,
              "description" => "Shared universe"
            }
          },
          %{
            "ordinal" => "1",
            "position" => %{"label" => "1", "sortKey" => 1},
            "series" => %{
              "title" => "The Stormlight Archive",
              "bookCount" => 7,
              "description" => "Epic fantasy series on Roshar."
            }
          }
        ],
        "coverImage" => %{
          "sourceUrl" => "https://cdn.audiobookdb.org/book-cover/source.jpg:book",
          "url" => "https://cdn.audiobookdb.org/book-cover"
        },
        "matchedReleaseId" => "pEGcDpnVBJ9K",
        "releases" => [
          %{
            "id" => "pEGcDpnVBJ9K",
            "title" => "The Way of Kings",
            "subtitle" => "Book One of the Stormlight Archive",
            "disambiguation" => "unabridged",
            "duration" => "45:30:24",
            "isbn" => "9781427209764",
            "language" => %{"name" => "English"},
            "releaseDate" => "2010-08-31T00:00:00Z",
            "people" => [
              %{"person" => %{"name" => "Michael Kramer"}, "role" => %{"name" => "Narrator"}},
              %{"person" => %{"name" => "Kate Reading"}, "role" => %{"name" => "Narrator"}}
            ],
            "publishers" => [%{"creditedName" => "Macmillan Audio", "name" => "Macmillan Audio"}],
            "images" => [
              %{
                "sourceUrl" => "https://cdn.audiobookdb.org/rel-us/source.jpg:book",
                "url" => "https://cdn.audiobookdb.org/rel-us"
              }
            ]
          },
          %{
            "id" => "hXCVgjH4wRik",
            "title" => "The Way of Kings",
            "disambiguation" => "unabridged",
            "duration" => "45:29:58",
            "isbn" => "9781409141174",
            "language" => %{"name" => "English"},
            "releaseDate" => "2011-05-26T00:00:00Z",
            "people" => [
              %{"person" => %{"name" => "Kate Reading"}, "role" => %{"name" => "Narrator"}},
              %{"person" => %{"name" => "Michael Kramer"}, "role" => %{"name" => "Narrator"}}
            ],
            "publishers" => [%{"creditedName" => "Gollancz", "name" => "Gollancz"}],
            "images" => [
              %{
                "sourceUrl" => "https://cdn.audiobookdb.org/rel-uk/source.jpg:book",
                "url" => "https://cdn.audiobookdb.org/rel-uk"
              }
            ]
          }
        ]
      },
      overrides
    )
  end

  describe "AudiobookDBClient.fetch_by_asin/2" do
    test "fetches by ASIN, selects matchedReleaseId, and normalizes all fields" do
      Req.Test.expect(Sonnet.Metadata, fn conn ->
        assert conn.host == "api.audiobookdb.org"
        assert conn.request_path == "/api/audiobooks/external/audible/B003ZWFO7E"
        Req.Test.json(conn, audiobookdb_book_payload())
      end)

      assert {:ok, %Result{} = result} = AudiobookDBClient.fetch_by_asin(" b003zwfo7e ")
      assert result.id == "pEGcDpnVBJ9K"
      assert result.book_id == "tWXJnnHnhxBk"
      assert result.release_id == "pEGcDpnVBJ9K"
      assert result.asin == "B003ZWFO7E"
      assert result.isbn == "9781427209764"
      assert result.title == "The Way of Kings"
      assert result.subtitle == "Book One of the Stormlight Archive"
      assert Result.author(result) == "Brandon Sanderson"
      assert Result.narrator(result) == "Michael Kramer, Kate Reading"
      assert result.description == "On Roshar, a world of stone and relentless storms."
      assert result.published_year == 2010
      assert result.publisher == "Macmillan Audio"
      assert result.language == "English"
      assert result.disambiguation == "unabridged"
      assert result.genres == ["Science Fiction", "Fantasy"]
      assert result.cover_url == "https://cdn.audiobookdb.org/rel-us/source.jpg:book"
      assert result.runtime_length_min == 2730

      assert result.series == %{
               name: "The Stormlight Archive",
               position: "1",
               sort_key: 1.0,
               description: "Epic fantasy series on Roshar."
             }
    end

    test "selects most specific numbered series by bookCount and ignores 0-ordinal universes" do
      most_specific =
        AudiobookDBClient.parse_asin_match(
          audiobookdb_book_payload(%{
            "series" => [
              %{
                "ordinal" => "4",
                "position" => %{"label" => "4", "sortKey" => 4},
                "series" => %{"title" => "The Mistborn Saga", "bookCount" => 10}
              },
              %{
                "ordinal" => "1",
                "position" => %{"label" => "1", "sortKey" => 1},
                "series" => %{"title" => "Wax and Wayne", "bookCount" => 4}
              }
            ]
          }),
          "B005Z632K0"
        )

      assert most_specific.series == %{
               name: "Wax and Wayne",
               position: "1",
               sort_key: 1.0,
               description: nil
             }

      universe_only =
        AudiobookDBClient.parse_asin_match(
          audiobookdb_book_payload(%{
            "series" => [
              %{
                "ordinal" => "0",
                "position" => %{"label" => "0", "sortKey" => 0},
                "series" => %{"title" => "The Cosmere", "bookCount" => 29}
              }
            ]
          }),
          "B0007OB49G"
        )

      assert universe_only.series == nil
    end

    test "rejects invalid ASINs and maps 404/429" do
      assert {:error, :invalid_asin} = AudiobookDBClient.fetch_by_asin("not an asin!")
      assert {:error, :invalid_asin} = AudiobookDBClient.fetch_by_asin("")

      Req.Test.expect(Sonnet.Metadata, fn conn ->
        Plug.Conn.send_resp(conn, 404, "Not found")
      end)

      assert {:error, :not_found} = AudiobookDBClient.fetch_by_asin("B000000000")

      Req.Test.expect(Sonnet.Metadata, fn conn ->
        Plug.Conn.send_resp(conn, 429, "Too Many Requests")
      end)

      assert {:error, :rate_limited} = AudiobookDBClient.fetch_by_asin("B003ZWFO7E")
    end

    test "returns :invalid_response when 200 body is not a map" do
      Req.Test.expect(Sonnet.Metadata, fn conn ->
        Req.Test.json(conn, ["not", "a", "map"])
      end)

      assert {:error, :invalid_response} = AudiobookDBClient.fetch_by_asin("B003ZWFO7E")

      Req.Test.expect(Sonnet.Metadata, fn conn ->
        Req.Test.json(conn, ["not", "a", "map"])
      end)

      assert {:error, :invalid_response} = AudiobookDBClient.fetch_release_details("pEGcDpnVBJ9K")
    end

    test "matches release by ASIN when matchedReleaseId is absent and keeps ID-less release IDs unique" do
      payload =
        audiobookdb_book_payload(%{
          "matchedReleaseId" => nil,
          "releases" => [
            %{
              "id" => "rel-1",
              "title" => "First Release",
              "publishers" => [%{"name" => "Other Pub"}]
            },
            %{
              "id" => "rel-2",
              "title" => "Second Release",
              "publishers" => [%{"name" => "Target Pub"}],
              "external" => [
                %{"category" => %{"title" => "Audible"}, "itemId" => "B003ZWFO7E"}
              ]
            }
          ]
        })

      matched = AudiobookDBClient.parse_asin_match(payload, "B003ZWFO7E")
      assert matched.release_id == "rel-2"
      assert matched.publisher == "Target Pub"

      idless_payload =
        audiobookdb_book_payload(%{
          "releases" => [
            %{"title" => "Edition A"},
            %{"title" => "Edition B"}
          ]
        })

      [first, second] = AudiobookDBClient.parse_book_releases(idless_payload)
      assert first.id != second.id
    end
  end

  describe "AudiobookDBClient.search/2" do
    test "sends X-API-Key, searches books with person filter, and expands releases" do
      Req.Test.stub(Sonnet.Metadata, fn conn ->
        assert Plug.Conn.get_req_header(conn, "x-api-key") == ["test-audiobookdb-key"]

        case {conn.method, conn.request_path} do
          {"POST", "/api/search"} ->
            Req.Test.json(conn, [%{"id" => "tWXJnnHnhxBk"}])

          {"GET", "/api/books/tWXJnnHnhxBk"} ->
            Req.Test.json(conn, audiobookdb_book_payload())
        end
      end)

      assert {:ok, [us_rel, uk_rel]} =
               AudiobookDBClient.search(%{title: "Way of Kings", author: "Sanderson"})

      assert us_rel.release_id == "pEGcDpnVBJ9K"
      assert us_rel.publisher == "Macmillan Audio"
      assert uk_rel.release_id == "hXCVgjH4wRik"
      assert uk_rel.publisher == "Gollancz"
    end

    test "returns :missing_api_key when no API key is configured and maps 401/403 to :invalid_api_key" do
      assert AudiobookDBClient.configured?() == true
      assert AudiobookDBClient.configured?(api_key: nil) == false

      assert {:error, :missing_api_key} =
               AudiobookDBClient.search(%{title: "Way of Kings"}, api_key: nil)

      assert {:error, :missing_api_key} =
               AudiobookDBClient.fetch_by_asin("B003ZWFO7E", api_key: "")

      Req.Test.expect(Sonnet.Metadata, fn conn ->
        Plug.Conn.send_resp(conn, 401, "Unauthorized")
      end)

      assert {:error, :invalid_api_key} =
               AudiobookDBClient.search(%{title: "Way of Kings"}, api_key: "bad-key")
    end

    test "handles blank and too-short queries cleanly" do
      assert {:ok, []} = AudiobookDBClient.search(%{title: "   "})
      assert {:error, :query_too_short} = AudiobookDBClient.search(%{title: "ab"})
    end

    test "sends title and person filter directly and surfaces hydration errors when all fail" do
      Req.Test.stub(Sonnet.Metadata, fn conn ->
        case {conn.method, conn.request_path} do
          {"POST", "/api/search"} ->
            {:ok, raw, conn} = Plug.Conn.read_body(conn)
            body = Jason.decode!(raw)

            assert body == %{
                     "q" => "Way of Kings",
                     "type" => "books",
                     "filters" => %{"person" => "Brandon Sanderson"}
                   }

            Req.Test.json(conn, [%{"id" => "tWXJnnHnhxBk"}])

          {"GET", "/api/books/tWXJnnHnhxBk"} ->
            Plug.Conn.send_resp(conn, 429, "Rate limited")
        end
      end)

      assert {:error, :rate_limited} =
               AudiobookDBClient.search(%{title: "Way of Kings", author: "Brandon Sanderson"})
    end

    test "ranks exact title and higher releaseCount books above single-release sidekicks" do
      Req.Test.stub(Sonnet.Metadata, fn conn ->
        case {conn.method, conn.request_path} do
          {"POST", "/api/search"} ->
            Req.Test.json(conn, [
              %{
                "id" => "sidekick1",
                "title" => "The Martian",
                "subtitle" => "A Sidekick",
                "releaseCount" => 1,
                "people" => [
                  %{"person" => %{"name" => "WeLoveNovels"}, "role" => %{"name" => "Author"}}
                ]
              },
              %{
                "id" => "canonical1",
                "title" => "The Martian",
                "releaseCount" => 3,
                "image" => %{"url" => "https://cdn.audiobookdb.org/x"},
                "people" => [
                  %{"person" => %{"name" => "Andy Weir"}, "role" => %{"name" => "Author"}}
                ]
              }
            ])

          {"GET", "/api/books/canonical1"} ->
            Req.Test.json(
              conn,
              audiobookdb_book_payload(%{
                "id" => "canonical1",
                "title" => "The Martian",
                "releases" => [%{"id" => "relCanon", "title" => "The Martian"}]
              })
            )

          {"GET", "/api/books/sidekick1"} ->
            Req.Test.json(
              conn,
              audiobookdb_book_payload(%{
                "id" => "sidekick1",
                "title" => "The Martian",
                "releases" => [%{"id" => "relSidekick", "title" => "The Martian"}]
              })
            )
        end
      end)

      assert {:ok, [first, second]} = AudiobookDBClient.search(%{title: "The Martian"})
      assert first.release_id == "relCanon"
      assert second.release_id == "relSidekick"
    end
  end

  describe "Metadata.search/2 and apply_to_book/3" do
    test "returns empty list when ASIN lookup returns 404" do
      Req.Test.expect(Sonnet.Metadata, fn conn ->
        Plug.Conn.send_resp(conn, 404, "Not found")
      end)

      assert {:ok, []} = Metadata.search(%{asin: "B000000000"})
    end

    test "enriches Audible ASIN from release endpoint, downloads cover, and updates book" do
      book =
        book_fixture(%{
          "title" => "Way of Kings (Local)",
          "author" => "B. Sanderson"
        })

      [result | _] =
        AudiobookDBClient.parse_book_releases(
          audiobookdb_book_payload(%{
            "series" => [
              %{
                "ordinal" => "1",
                "position" => %{"label" => "1", "sortKey" => 1},
                "series" => %{
                  "title" => "Stormlight Apply #{System.unique_integer([:positive])}",
                  "bookCount" => 7,
                  "description" => "Epic fantasy series on Roshar."
                }
              }
            ]
          })
        )

      assert result.asin == nil

      Req.Test.stub(Sonnet.Metadata, fn conn ->
        case {conn.host, conn.request_path} do
          {"api.audiobookdb.org", "/api/releases/pEGcDpnVBJ9K"} ->
            Req.Test.json(conn, %{
              "id" => "pEGcDpnVBJ9K",
              "external" => [
                %{"category" => %{"title" => "Audible"}, "itemId" => "B003ZWFO7E"}
              ]
            })

          {"cdn.audiobookdb.org", "/rel-us/source.jpg:book"} ->
            conn
            |> Plug.Conn.put_resp_content_type("image/jpeg")
            |> Plug.Conn.send_resp(200, <<255, 216, 255, 224, 0, 16, "JFIF">>)
        end
      end)

      {:ok, updated} =
        Metadata.apply_to_book(book, result,
          cover_uploader: fn binary, ext ->
            assert is_binary(binary)
            assert ext == ".jpg"
            {:ok, "covers/imported-test.jpg"}
          end
        )

      assert updated.title == "The Way of Kings"
      assert updated.subtitle == "Book One of the Stormlight Archive"
      assert updated.author == "Brandon Sanderson"
      assert updated.narrator == "Michael Kramer, Kate Reading"
      assert updated.asin == "B003ZWFO7E"
      assert updated.isbn == "9781427209764"
      assert updated.published_year == 2010
      assert updated.publisher == "Macmillan Audio"
      assert updated.language == "English"
      assert updated.genres == ["Science Fiction", "Fantasy"]
      assert updated.cover_s3_key == "covers/imported-test.jpg"

      preloaded = Repo.preload(updated, collection_items: :collection)
      assert [item] = preloaded.collection_items
      assert item.collection.name == result.series.name
      assert item.collection.description == "Epic fantasy series on Roshar."
      assert item.sequence == "1"
    end

    test "collates books into the matched series collection in sequence order regardless of match order" do
      series_name = "Ordered Series #{System.unique_integer([:positive])}"
      book_three = book_fixture(%{"title" => "Book Three"})
      book_one = book_fixture(%{"title" => "Book One"})
      novella = book_fixture(%{"title" => "Novella 2.5"})

      make_result = fn title, pos, sort_key ->
        %Result{
          title: title,
          series: %{
            name: series_name,
            position: pos,
            sort_key: sort_key,
            description: "Series synopsis"
          }
        }
      end

      # Match out of order: #3, then #1, then #2.5
      assert {:ok, _} = Metadata.apply_to_book(book_three, make_result.("Book Three", "3", 3.0))
      assert {:ok, _} = Metadata.apply_to_book(book_one, make_result.("Book One", "1", 1.0))
      assert {:ok, _} = Metadata.apply_to_book(novella, make_result.("Novella 2.5", "2.5", 2.5))

      # Re-matching book_three is idempotent and updates sequence cleanly
      assert {:ok, _} = Metadata.apply_to_book(book_three, make_result.("Book Three", "3", 3.0))

      {:ok, col_row} = Library.find_or_create_collection(series_name)
      detail = Library.get_collection!(col_row.id)
      assert detail.description == "Series synopsis"

      assert Enum.map(detail.collection_items, &{&1.book.id, &1.sequence, &1.position}) == [
               {book_one.id, "1", 0},
               {novella.id, "2.5", 1},
               {book_three.id, "3", 2}
             ]
    end

    test "returns error when cover download fails" do
      book = book_fixture()
      result = AudiobookDBClient.parse_asin_match(audiobookdb_book_payload(), "B003ZWFO7E")

      Req.Test.expect(Sonnet.Metadata, fn conn ->
        Plug.Conn.send_resp(conn, 404, "Not found")
      end)

      assert {:error, {:cover_download_failed, {:http_error, 404}}} =
               Metadata.apply_to_book(book, result)
    end

    test "blocks SSRF cover URLs via ReqSSRF including redirects" do
      book = book_fixture()

      for unsafe_url <- [
            "http://127.0.0.1/secret.jpg",
            "http://169.254.169.254/latest/meta-data/",
            "http://localhost/cover.jpg",
            "file:///etc/passwd"
          ] do
        result = %Result{title: "Test", cover_url: unsafe_url}

        assert {:error, {:cover_download_failed, %ReqSSRF.BlockedError{}}} =
                 Metadata.apply_to_book(book, result)
      end

      Req.Test.expect(Sonnet.Metadata, fn conn ->
        conn
        |> Plug.Conn.put_resp_header("location", "http://127.0.0.1/internal.jpg")
        |> Plug.Conn.send_resp(302, "")
      end)

      redirect_result = %Result{
        title: "Redirect Test",
        cover_url: "https://cdn.audiobookdb.org/redirect-cover.jpg"
      }

      assert {:error, {:cover_download_failed, %ReqSSRF.BlockedError{}}} =
               Metadata.apply_to_book(book, redirect_result)
    end

    test "rejects oversized covers (>15 MB) while streaming" do
      book = book_fixture()

      Req.Test.expect(Sonnet.Metadata, fn conn ->
        conn = Plug.Conn.send_chunked(conn, 200)
        chunk = :binary.copy(<<0>>, 4_000_000)

        Enum.reduce_while(1..5, conn, fn _i, acc ->
          case Plug.Conn.chunk(acc, chunk) do
            {:ok, next_conn} -> {:cont, next_conn}
            {:error, _} -> {:halt, acc}
          end
        end)
      end)

      result = %Result{
        title: "Huge Cover Book",
        cover_url: "https://cdn.audiobookdb.org/huge-cover.jpg"
      }

      assert {:error, {:cover_download_failed, :cover_too_large}} =
               Metadata.apply_to_book(book, result)
    end

    test "persists full-cast metadata strings longer than 255 characters" do
      book = book_fixture(%{"title" => "Full Cast Book"})

      narrators = Enum.map(1..35, &"Narrator Person Number #{&1}")
      long_narrator_string = Enum.join(narrators, ", ")
      assert String.length(long_narrator_string) > 255

      result = %Result{
        title: "Full Cast Book",
        narrators: narrators
      }

      assert {:ok, updated} = Metadata.apply_to_book(book, result)
      assert updated.narrator == long_narrator_string
    end

    test "formats changeset and custom default error messages" do
      changeset = Sonnet.Library.Book.changeset(%Sonnet.Library.Book{}, %{title: nil})
      assert Metadata.error_message(changeset) == "Could not update book metadata"

      assert Metadata.error_message(:unexpected, "Could not update book metadata") ==
               "Could not update book metadata"

      assert Metadata.error_message(:unexpected) == "Metadata lookup failed"
    end
  end

  describe "SonnetWeb.Params" do
    test "parses positive IDs and restricts safe_return_to to /library paths" do
      assert {:ok, 42} = SonnetWeb.Params.parse_id("42")
      assert {:ok, 7} = SonnetWeb.Params.parse_id(7)
      assert :error = SonnetWeb.Params.parse_id("0")
      assert :error = SonnetWeb.Params.parse_id("-5")
      assert :error = SonnetWeb.Params.parse_id("abc")

      assert SonnetWeb.Params.safe_return_to("/library") == "/library"

      assert SonnetWeb.Params.safe_return_to("/library/collections/1?path=2") ==
               "/library/collections/1?path=2"

      assert SonnetWeb.Params.safe_return_to("/library-other") == "/library"
      assert SonnetWeb.Params.safe_return_to("//evil.com/library") == "/library"
      assert SonnetWeb.Params.safe_return_to("https://evil.com/library") == "/library"
      assert SonnetWeb.Params.safe_return_to("/library\\@evil.com", "/fallback") == "/fallback"
    end
  end
end

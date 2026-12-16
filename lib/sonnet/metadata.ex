defmodule Sonnet.Metadata do
  @moduledoc """
  External audiobook metadata lookup via AudiobookDB and atomic application of
  matched metadata to books.
  """

  alias Sonnet.Library
  alias Sonnet.Library.Book
  alias Sonnet.Media
  alias Sonnet.Metadata.AudiobookDBClient
  alias Sonnet.Metadata.Result

  @max_cover_bytes 15_000_000
  @cover_timeout_ms 15_000
  @cover_request_timeout_ms 30_000
  @allowed_cover_extensions ~w(.jpg .jpeg .png .webp .gif .bmp)

  defdelegate configured?(opts \\ []), to: AudiobookDBClient

  @doc """
  Looks up a single audiobook release by Audible ASIN via AudiobookDB.
  """
  def lookup_by_asin(asin, opts \\ []) do
    AudiobookDBClient.fetch_by_asin(asin, opts)
  end

  @doc """
  Searches AudiobookDB for candidate audiobook matches.

  If `:asin` is non-blank in `query`, performs a direct ASIN lookup.
  Otherwise searches AudiobookDB by title/author/keywords and returns hydrated
  release candidates.
  """
  def search(query, opts \\ []) when is_map(query) or is_list(query) do
    query = Map.new(query)
    asin = blank_to_nil(Map.get(query, :asin))

    if asin do
      case lookup_by_asin(asin, opts) do
        {:ok, %Result{} = result} -> {:ok, [result]}
        {:error, :not_found} -> {:ok, []}
        {:error, reason} -> {:error, reason}
      end
    else
      AudiobookDBClient.search(query, opts)
    end
  end

  @doc """
  Applies all non-empty metadata fields from `result` onto `book`, enriching
  release-level external IDs (e.g. Audible ASIN) when available, downloading
  the cover image when present, and atomically updating the book and its series
  collection in a single transaction.
  """
  def apply_to_book(%Book{} = book, %Result{} = result, opts \\ []) do
    enriched = maybe_enrich_release_details(result, opts)

    with {:ok, attrs} <- build_update_attrs(enriched, opts) do
      Library.apply_book_metadata(book.id, attrs, enriched.series)
    end
  end

  @doc """
  Formats lookup and apply error reasons into user-facing messages.
  """
  def error_message(reason, default \\ "Metadata lookup failed")

  def error_message(:missing_api_key, _default),
    do: "AudiobookDB API key is not configured (set SONNET_AUDIOBOOKDB_API_KEY)"

  def error_message(:invalid_api_key, _default), do: "AudiobookDB API key was rejected"
  def error_message(:invalid_asin, _default), do: "Invalid ASIN format"
  def error_message(:query_too_short, _default), do: "Enter at least 3 characters to search"

  def error_message(:rate_limited, _default),
    do: "Rate limited by AudiobookDB — try again shortly"

  def error_message({:http_error, status}, _default), do: "AudiobookDB returned HTTP #{status}"
  def error_message({:cover_download_failed, _}, _default), do: "Could not download cover image"
  def error_message(:not_found, _default), do: "Book not found"
  def error_message(:collection_not_found, _default), do: "Could not update book metadata"
  def error_message(%Ecto.Changeset{}, _default), do: "Could not update book metadata"
  def error_message(_, default), do: default

  defp maybe_enrich_release_details(%Result{asin: nil, release_id: release_id} = result, opts)
       when is_binary(release_id) and release_id != "" do
    case AudiobookDBClient.fetch_release_details(release_id, opts) do
      {:ok, details} ->
        %{
          result
          | asin: result.asin || details.asin,
            isbn: result.isbn || details.isbn,
            publisher: result.publisher || details.publisher
        }

      _ ->
        result
    end
  end

  defp maybe_enrich_release_details(result, _opts), do: result

  defp build_update_attrs(%Result{} = result, opts) do
    attrs =
      %{}
      |> maybe_put_attr("title", result.title)
      |> maybe_put_attr("subtitle", result.subtitle)
      |> maybe_put_attr("author", Result.author(result))
      |> maybe_put_attr("narrator", Result.narrator(result))
      |> maybe_put_attr("description", result.description)
      |> maybe_put_attr("published_year", result.published_year)
      |> maybe_put_attr("publisher", result.publisher)
      |> maybe_put_attr("asin", result.asin)
      |> maybe_put_attr("isbn", result.isbn)
      |> maybe_put_attr("language", result.language)
      |> maybe_put_genres(result.genres)

    if blank?(result.cover_url) do
      {:ok, attrs}
    else
      case download_and_upload_cover(result.cover_url, opts) do
        {:ok, cover_s3_key} -> {:ok, Map.put(attrs, "cover_s3_key", cover_s3_key)}
        {:error, reason} -> {:error, {:cover_download_failed, reason}}
      end
    end
  end

  defp maybe_put_attr(attrs, key, value) do
    if blank?(value), do: attrs, else: Map.put(attrs, key, value)
  end

  defp maybe_put_genres(attrs, genres) when is_list(genres) and genres != [] do
    Map.put(attrs, "genres", genres)
  end

  defp maybe_put_genres(attrs, _genres), do: attrs

  defp download_and_upload_cover(url, opts) do
    cover_uploader = Keyword.get(opts, :cover_uploader, &Media.process_cover_binary/2)

    req =
      Req.new(
        url: url,
        decode_body: false,
        max_redirects: 3,
        receive_timeout: @cover_timeout_ms,
        request_timeout: @cover_request_timeout_ms,
        retry: false,
        into: &bounded_cover_collector/2
      )
      |> ReqSSRF.attach()
      |> Req.merge(configured_req_opts())
      |> Req.merge(Keyword.get(opts, :req_opts, []))

    case Req.get(req) do
      {:ok, %Req.Response{status: 200, body: :too_large}} ->
        {:error, :cover_too_large}

      {:ok, %Req.Response{status: 200, body: {chunks, size}} = resp}
      when size > 0 and size <= @max_cover_bytes ->
        body = chunks |> Enum.reverse() |> IO.iodata_to_binary()
        ext = infer_image_extension(url, resp)
        cover_uploader.(body, ext)

      {:ok, %Req.Response{status: 200, body: body} = resp}
      when is_binary(body) and byte_size(body) > 0 and byte_size(body) <= @max_cover_bytes ->
        ext = infer_image_extension(url, resp)
        cover_uploader.(body, ext)

      {:ok, %Req.Response{status: 200}} ->
        {:error, :invalid_cover_size}

      {:ok, %Req.Response{status: status}} ->
        {:error, {:http_error, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp bounded_cover_collector({:data, chunk}, {req, resp}) do
    {chunks, size} =
      case resp.body do
        {chunks, size} -> {chunks, size}
        _ -> {[], 0}
      end

    new_size = size + byte_size(chunk)

    if new_size > @max_cover_bytes do
      {:halt, {req, %{resp | body: :too_large}}}
    else
      {:cont, {req, %{resp | body: {[chunk | chunks], new_size}}}}
    end
  end

  defp infer_image_extension(url, resp) do
    with [content_type | _] <- Req.Response.get_header(resp, "content-type"),
         {:ok, type, subtype, _params} <- Plug.Conn.Utils.media_type(content_type),
         [ext | _] <- MIME.extensions("#{type}/#{subtype}"),
         dotted when dotted in @allowed_cover_extensions <- ".#{ext}" do
      dotted
    else
      _ -> extension_from_url(url)
    end
  end

  defp extension_from_url(url) do
    case URI.parse(url).path do
      path when is_binary(path) ->
        clean_path = path |> String.split(":") |> hd()

        case String.downcase(Path.extname(clean_path)) do
          ext when ext in @allowed_cover_extensions -> ext
          _ -> ".jpg"
        end

      _ ->
        ".jpg"
    end
  end

  defp configured_req_opts do
    Application.get_env(:sonnet, Sonnet.Metadata, [])
    |> Keyword.get(:req_opts, [])
  end

  defp blank?(nil), do: true
  defp blank?(""), do: true
  defp blank?(val) when is_binary(val), do: String.trim(val) == ""
  defp blank?([]), do: true
  defp blank?(_), do: false

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(_), do: nil
end

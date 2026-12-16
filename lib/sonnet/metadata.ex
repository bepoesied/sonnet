defmodule Sonnet.Metadata do
  @moduledoc """
  External audiobook metadata lookup (Audible + Audnexus), field diffing,
  selective application to books, and backfill queue queries.
  """

  import Ecto.Query, warn: false

  alias Sonnet.Library
  alias Sonnet.Library.Book
  alias Sonnet.Library.CollectionItem
  alias Sonnet.Media
  alias Sonnet.Metadata.AudibleClient
  alias Sonnet.Metadata.AudnexusClient
  alias Sonnet.Metadata.Result
  alias Sonnet.Repo

  @allowed_field_map %{
    "title" => :title,
    "subtitle" => :subtitle,
    "author" => :author,
    "narrator" => :narrator,
    "description" => :description,
    "published_year" => :published_year,
    "publisher" => :publisher,
    "asin" => :asin,
    "isbn" => :isbn,
    "language" => :language,
    "genres" => :genres,
    "cover" => :cover,
    "series_primary" => :series_primary,
    "series_secondary" => :series_secondary
  }

  @max_cover_bytes 15_000_000
  @cover_timeout_ms 15_000

  defdelegate regions, to: AudibleClient

  @doc """
  Looks up a single audiobook by Audible ASIN via Audnexus.
  """
  def lookup_by_asin(asin, opts \\ []) do
    AudnexusClient.fetch_book(asin, opts)
  end

  @doc """
  Searches for candidate audiobook matches.

  If `:asin` / `"asin"` is non-blank in `query`, performs a direct Audnexus lookup.
  Otherwise searches the Audible catalog for candidate ASINs and hydrates each
  concurrently via Audnexus, preserving Audible relevance ordering.
  """
  def search(query, opts \\ []) when is_map(query) or is_list(query) do
    query = Map.new(query)
    region = AudibleClient.normalize_region(Map.get(query, :region) || Map.get(query, "region"))
    asin = blank_to_nil(Map.get(query, :asin) || Map.get(query, "asin"))
    hydrate_opts = Keyword.put(opts, :region, region)

    if asin do
      case lookup_by_asin(asin, hydrate_opts) do
        {:ok, %Result{} = result} -> {:ok, [result]}
        {:error, :not_found} -> {:ok, []}
        {:error, reason} -> {:error, reason}
      end
    else
      with {:ok, asins} <- AudibleClient.search(query, opts) do
        results =
          asins
          |> Task.async_stream(
            fn candidate_asin -> AudnexusClient.fetch_book(candidate_asin, hydrate_opts) end,
            max_concurrency: 5,
            timeout: 15_000,
            on_timeout: :kill_task
          )
          |> Enum.flat_map(fn
            {:ok, {:ok, %Result{} = result}} -> [result]
            _ -> []
          end)

        {:ok, results}
      end
    end
  end

  @doc """
  Computes the list of candidate metadata updates for `book` from `result`.

  Each entry describes the current book value, proposed value, whether the field
  is currently missing on the book, whether both values already match, and whether
  the field should be selected by default.
  """
  def diff_fields(%Book{} = book, %Result{} = result) do
    book = ensure_collections_loaded(book)

    existing_collection_names =
      (book.collections || [])
      |> Enum.map(&String.downcase(String.trim(&1.name)))
      |> MapSet.new()

    scalar_rows =
      [
        build_cover_diff(book, result),
        build_scalar_diff(:title, "Title", book.title, result.title),
        build_scalar_diff(:subtitle, "Subtitle", book.subtitle, result.subtitle),
        build_scalar_diff(:author, "Author", book.author, Result.author(result)),
        build_scalar_diff(:narrator, "Narrator", book.narrator, Result.narrator(result)),
        build_scalar_diff(:description, "Description", book.description, result.description),
        build_scalar_diff(
          :published_year,
          "Published Year",
          book.published_year,
          result.published_year
        ),
        build_scalar_diff(:publisher, "Publisher", book.publisher, result.publisher),
        build_scalar_diff(:asin, "ASIN", book.asin, result.asin),
        build_scalar_diff(:isbn, "ISBN", book.isbn, result.isbn),
        build_scalar_diff(:language, "Language", book.language, result.language),
        build_genres_diff(book.genres, result.genres),
        build_series_diff(
          :series_primary,
          "Collection",
          result.series_primary,
          existing_collection_names,
          true
        ),
        build_series_diff(
          :series_secondary,
          "Secondary Collection",
          result.series_secondary,
          existing_collection_names,
          is_nil(result.series_primary)
        )
      ]

    Enum.reject(scalar_rows, &is_nil/1)
  end

  @doc """
  Applies the selected fields from `result` onto `book`, optionally downloading
  and storing the cover image and attaching the book to matched collections.
  """
  def apply_to_book(%Book{} = book, %Result{} = result, selected_fields, opts \\ []) do
    selected = normalize_selected_fields(selected_fields)

    with {:ok, attrs} <- build_update_attrs(result, selected, opts),
         {:ok, updated_book} <- maybe_update_book(book, attrs),
         :ok <-
           maybe_attach_series(updated_book.id, result.series_primary, :series_primary, selected),
         :ok <-
           maybe_attach_series(
             updated_book.id,
             result.series_secondary,
             :series_secondary,
             selected
           ) do
      {:ok, Library.get_book!(updated_book.id)}
    end
  end

  @doc """
  Lists books for the metadata backfill queue.

  Options:
  - `:filter` — `:missing` (default) or `:all`
  - `:search` — optional case-insensitive substring match against title/author/narrator/asin
  """
  def list_books_for_metadata(opts \\ []) do
    filter = Keyword.get(opts, :filter, :missing)
    search = opts |> Keyword.get(:search, "") |> to_string() |> String.trim()

    query =
      from(b in Book,
        order_by: [asc: fragment("lower(?)", b.title), asc: b.id]
      )

    query =
      case filter do
        :all ->
          query

        _ ->
          from(b in query,
            where:
              is_nil(b.asin) or b.asin == "" or
                is_nil(b.description) or b.description == "" or
                is_nil(b.published_year) or
                is_nil(b.cover_s3_key)
          )
      end

    query =
      if search != "" do
        pattern = "%#{escape_like(search)}%"

        from(b in query,
          where:
            ilike(b.title, ^pattern) or
              ilike(coalesce(b.author, ""), ^pattern) or
              ilike(coalesce(b.narrator, ""), ^pattern) or
              ilike(coalesce(b.asin, ""), ^pattern)
        )
      else
        query
      end

    Repo.all(query)
  end

  @doc """
  Returns the count of books currently missing core metadata fields.
  """
  def count_books_needing_metadata do
    from(b in Book,
      where:
        is_nil(b.asin) or b.asin == "" or
          is_nil(b.description) or b.description == "" or
          is_nil(b.published_year) or
          is_nil(b.cover_s3_key),
      select: count(b.id)
    )
    |> Repo.one()
  end

  @doc """
  Returns the next book needing metadata after `current_book_id` in alphabetical order,
  wrapping around if needed, or `nil` if no other books need metadata.
  """
  def next_book_needing_metadata(current_book_id) do
    books =
      list_books_for_metadata(filter: :missing)
      |> Enum.reject(&(&1.id == current_book_id))

    case books do
      [] ->
        nil

      list ->
        current = Repo.get(Book, current_book_id)

        if current do
          current_key = {String.downcase(current.title || ""), current.id}

          Enum.find(list, fn b ->
            {String.downcase(b.title || ""), b.id} > current_key
          end) || hd(list)
        else
          hd(list)
        end
    end
  end

  @doc """
  Returns a list of human-readable labels for key metadata fields missing on `book`.
  """
  def missing_fields(%Book{} = book) do
    []
    |> maybe_add(is_nil(book.cover_s3_key), "Cover")
    |> maybe_add(blank?(book.asin), "ASIN")
    |> maybe_add(blank?(book.description), "Description")
    |> maybe_add(is_nil(book.published_year), "Year")
    |> maybe_add(blank?(book.author), "Author")
    |> maybe_add(blank?(book.narrator), "Narrator")
    |> Enum.reverse()
  end

  defp maybe_add(acc, true, label), do: [label | acc]
  defp maybe_add(acc, false, _label), do: acc

  defp build_cover_diff(book, %Result{cover_url: cover_url}) do
    if blank?(cover_url) do
      nil
    else
      missing? = is_nil(book.cover_s3_key)

      %{
        field: :cover,
        key: "cover",
        label: "Cover",
        current: book.cover_s3_key,
        proposed: cover_url,
        missing?: missing?,
        same?: false,
        default_selected?: missing?
      }
    end
  end

  defp build_scalar_diff(field, label, current, proposed) do
    if blank?(proposed) do
      nil
    else
      missing? = blank?(current)
      same? = normalize_compare(current) == normalize_compare(proposed)

      %{
        field: field,
        key: Atom.to_string(field),
        label: label,
        current: current,
        proposed: proposed,
        missing?: missing?,
        same?: same?,
        default_selected?: missing? and not same?
      }
    end
  end

  defp build_genres_diff(_current, []), do: nil
  defp build_genres_diff(_current, nil), do: nil

  defp build_genres_diff(current, proposed) when is_list(proposed) do
    current_list = current || []
    missing? = current_list == []
    same? = Enum.map(current_list, &String.downcase/1) == Enum.map(proposed, &String.downcase/1)

    %{
      field: :genres,
      key: "genres",
      label: "Genres",
      current: current_list,
      proposed: proposed,
      missing?: missing?,
      same?: same?,
      default_selected?: missing? and not same?
    }
  end

  defp build_series_diff(_field, _label, nil, _existing_names, _default_when_missing?), do: nil

  defp build_series_diff(
         field,
         label,
         %{name: name} = series,
         existing_names,
         default_when_missing?
       ) do
    already_in_collection? = MapSet.member?(existing_names, String.downcase(String.trim(name)))

    %{
      field: field,
      key: Atom.to_string(field),
      label: label,
      current: if(already_in_collection?, do: name, else: nil),
      proposed: series,
      missing?: not already_in_collection?,
      same?: already_in_collection?,
      default_selected?: default_when_missing? and not already_in_collection?
    }
  end

  defp build_update_attrs(%Result{} = result, selected, opts) do
    attrs =
      %{}
      |> maybe_put_attr(selected, :title, "title", result.title)
      |> maybe_put_attr(selected, :subtitle, "subtitle", result.subtitle)
      |> maybe_put_attr(selected, :author, "author", Result.author(result))
      |> maybe_put_attr(selected, :narrator, "narrator", Result.narrator(result))
      |> maybe_put_attr(selected, :description, "description", result.description)
      |> maybe_put_attr(selected, :published_year, "published_year", result.published_year)
      |> maybe_put_attr(selected, :publisher, "publisher", result.publisher)
      |> maybe_put_attr(selected, :asin, "asin", result.asin)
      |> maybe_put_attr(selected, :isbn, "isbn", result.isbn)
      |> maybe_put_attr(selected, :language, "language", result.language)
      |> maybe_put_genres(selected, result.genres)

    if MapSet.member?(selected, :cover) and not blank?(result.cover_url) do
      case download_and_upload_cover(result.cover_url, opts) do
        {:ok, cover_s3_key} -> {:ok, Map.put(attrs, "cover_s3_key", cover_s3_key)}
        {:error, reason} -> {:error, {:cover_download_failed, reason}}
      end
    else
      {:ok, attrs}
    end
  end

  defp maybe_put_attr(attrs, selected, field, key, value) do
    if MapSet.member?(selected, field) and not blank?(value) do
      Map.put(attrs, key, value)
    else
      attrs
    end
  end

  defp maybe_put_genres(attrs, selected, genres) when is_list(genres) and genres != [] do
    if MapSet.member?(selected, :genres) do
      Map.put(attrs, "genres", genres)
    else
      attrs
    end
  end

  defp maybe_put_genres(attrs, _selected, _genres), do: attrs

  defp maybe_update_book(book, attrs) when map_size(attrs) == 0, do: {:ok, book}

  defp maybe_update_book(book, attrs) do
    Library.update_book(book.id, attrs)
  end

  defp maybe_attach_series(_book_id, nil, _field, _selected), do: :ok

  defp maybe_attach_series(book_id, %{name: name, position: position}, field, selected) do
    if MapSet.member?(selected, field) and not blank?(name) do
      with {:ok, collection} <- Library.find_or_create_collection(name) do
        case Repo.get_by(CollectionItem, collection_id: collection.id, book_id: book_id) do
          nil ->
            case Library.add_book_to_collection(collection.id, book_id, sequence: position) do
              {:ok, _item} -> :ok
              {:error, reason} -> {:error, reason}
            end

          %CollectionItem{} = existing ->
            if blank?(existing.sequence) and not blank?(position) do
              case Library.update_collection_item(existing.id, %{sequence: position}) do
                {:ok, _item} -> :ok
                {:error, reason} -> {:error, reason}
              end
            else
              :ok
            end
        end
      end
    else
      :ok
    end
  end

  defp download_and_upload_cover(url, opts) do
    case URI.parse(url) do
      %URI{scheme: scheme, host: host}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        do_download_and_upload_cover(url, opts)

      _ ->
        {:error, :invalid_cover_url}
    end
  end

  defp do_download_and_upload_cover(url, opts) do
    request_opts =
      [
        url: url,
        decode_body: false,
        receive_timeout: @cover_timeout_ms,
        retry: false
      ]
      |> Keyword.merge(configured_req_opts())
      |> Keyword.merge(Keyword.get(opts, :req_opts, []))

    cover_uploader = Keyword.get(opts, :cover_uploader, &Media.process_cover_upload/2)

    case Req.get(request_opts) do
      {:ok, %Req.Response{status: 200, body: body, headers: headers}}
      when is_binary(body) and byte_size(body) > 0 and byte_size(body) <= @max_cover_bytes ->
        ext = infer_image_extension(url, headers)

        try do
          s3_key =
            Media.with_temp_dir(fn work_dir ->
              temp_path = Path.join(work_dir, "cover#{ext}")
              File.write!(temp_path, body)
              cover_uploader.(temp_path, "cover#{ext}")
            end)

          {:ok, s3_key}
        rescue
          error ->
            {:error, Exception.message(error)}
        end

      {:ok, %Req.Response{status: 200, body: body}} when is_binary(body) ->
        {:error, :invalid_cover_size}

      {:ok, %Req.Response{status: status}} ->
        {:error, {:http_error, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp infer_image_extension(url, headers) do
    content_type =
      headers
      |> Map.get("content-type", [])
      |> List.first()
      |> to_string()
      |> String.downcase()

    cond do
      String.contains?(content_type, "png") -> ".png"
      String.contains?(content_type, "webp") -> ".webp"
      String.contains?(content_type, "gif") -> ".gif"
      String.contains?(content_type, "jpeg") or String.contains?(content_type, "jpg") -> ".jpg"
      true -> extension_from_url(url)
    end
  end

  defp extension_from_url(url) do
    case URI.parse(url).path do
      path when is_binary(path) ->
        case String.downcase(Path.extname(path)) do
          ext when ext in [".jpg", ".jpeg", ".png", ".webp", ".gif", ".bmp"] -> ext
          _ -> ".jpg"
        end

      _ ->
        ".jpg"
    end
  end

  defp normalize_selected_fields(fields) do
    fields
    |> Enum.reduce(MapSet.new(), fn
      field, acc when is_atom(field) ->
        if field in Map.values(@allowed_field_map), do: MapSet.put(acc, field), else: acc

      field, acc when is_binary(field) ->
        case Map.fetch(@allowed_field_map, field) do
          {:ok, atom} -> MapSet.put(acc, atom)
          :error -> acc
        end

      _, acc ->
        acc
    end)
  end

  defp ensure_collections_loaded(%Book{} = book) do
    if Ecto.assoc_loaded?(book.collections) do
      book
    else
      Repo.preload(book, :collections)
    end
  end

  defp configured_req_opts do
    Application.get_env(:sonnet, Sonnet.Metadata, [])
    |> Keyword.get(:req_opts, [])
  end

  defp normalize_compare(val) when is_binary(val), do: String.trim(val)
  defp normalize_compare(val), do: val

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

  defp escape_like(term) do
    term
    |> String.replace("\\", "\\\\")
    |> String.replace("%", "\\%")
    |> String.replace("_", "\\_")
  end
end

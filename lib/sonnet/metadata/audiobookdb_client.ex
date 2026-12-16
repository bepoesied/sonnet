defmodule Sonnet.Metadata.AudiobookDBClient do
  @moduledoc """
  Client for the AudiobookDB public API (`https://api.audiobookdb.org/api`).

  Requires an API key configured via `SONNET_AUDIOBOOKDB_API_KEY`.
  """

  alias Sonnet.Metadata.Result

  @base_url "https://api.audiobookdb.org/api"
  @user_agent "Sonnet/0.1 (https://github.com/bepoesied/sonnet)"
  @default_book_limit 8
  @default_timeout_ms 10_000
  @asin_regex ~r/^[A-Z0-9]{8,14}$/

  @doc """
  Returns `true` when an AudiobookDB API key is configured.
  """
  def configured?(opts \\ []) do
    match?({:ok, _}, fetch_api_key(opts))
  end

  @doc """
  Looks up an audiobook release directly by Audible ASIN.
  """
  def fetch_by_asin(asin, opts \\ [])

  def fetch_by_asin(asin, opts) when is_binary(asin) do
    normalized_asin = asin |> String.trim() |> String.upcase()

    if Regex.match?(@asin_regex, normalized_asin) do
      with {:ok, client} <- req_client(opts),
           {:ok, body} when is_map(body) <-
             client
             |> Req.get(
               url: "/audiobooks/external/audible/:asin",
               path_params: [asin: normalized_asin]
             )
             |> handle_response() do
        {:ok, parse_asin_match(body, normalized_asin)}
      else
        {:ok, _} -> {:error, :invalid_response}
        {:error, reason} -> {:error, reason}
      end
    else
      {:error, :invalid_asin}
    end
  end

  def fetch_by_asin(_asin, _opts), do: {:error, :invalid_asin}

  @doc """
  Fetches a single AudiobookDB book record and expands its releases into
  `%Result{}` candidates.
  """
  def fetch_book(book_id, opts \\ []) when is_binary(book_id) do
    with {:ok, client} <- req_client(opts) do
      fetch_book_with_client(client, book_id)
    end
  end

  @doc """
  Fetches a release record to enrich fields not included on the parent book
  endpoint (such as the Audible ASIN from `external` identifiers).
  """
  def fetch_release_details(release_id, opts \\ []) when is_binary(release_id) do
    with {:ok, client} <- req_client(opts),
         {:ok, body} when is_map(body) <-
           client
           |> Req.get(url: "/releases/:id", path_params: [id: release_id])
           |> handle_response() do
      {:ok,
       %{
         asin: extract_audible_asin(body["external"]),
         isbn: blank_to_nil(body["isbn"]),
         publisher: extract_publisher(body["publishers"])
       }}
    else
      {:ok, _} -> {:error, :invalid_response}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Searches AudiobookDB books directly with the user's title/author/keywords,
  ranks matches by title/author relevance and edition count, and hydrates their
  releases.
  """
  def search(query, opts \\ []) when is_map(query) or is_list(query) do
    query = Map.new(query)
    title = blank_to_nil(Map.get(query, :title))
    author = blank_to_nil(Map.get(query, :author))
    keywords = blank_to_nil(Map.get(query, :keywords))
    book_limit = Keyword.get(opts, :book_limit, @default_book_limit)

    text_query =
      [title, keywords]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" ")

    cond do
      text_query == "" and is_nil(author) ->
        {:ok, []}

      is_nil(author) and String.length(text_query) < 3 ->
        {:error, :query_too_short}

      true ->
        payload =
          %{q: text_query, type: "books"}
          |> then(fn body ->
            if author, do: Map.put(body, :filters, %{person: author}), else: body
          end)

        with {:ok, client} <- req_client(opts),
             {:ok, book_summaries} <-
               client |> Req.post(url: "/search", json: payload) |> handle_search_response() do
          book_ids =
            book_summaries
            |> rank_book_summaries(title, author)
            |> Enum.map(& &1["id"])
            |> Enum.filter(&(is_binary(&1) and &1 != ""))
            |> Enum.uniq()
            |> Enum.take(book_limit)

          hydrate_books(client, book_ids)
        end
    end
  end

  @doc false
  def parse_asin_match(book, asin) when is_map(book) do
    matched_release_id = blank_to_nil(book["matchedReleaseId"])
    releases = List.wrap(book["releases"])

    release =
      (matched_release_id && Enum.find(releases, &(is_map(&1) and &1["id"] == matched_release_id))) ||
        Enum.find(releases, fn r ->
          is_map(r) and
            case extract_audible_asin(r["external"]) do
              found when is_binary(found) -> String.upcase(found) == asin
              _ -> false
            end
        end) ||
        List.first(releases)

    build_result(book, release, asin)
  end

  @doc false
  def parse_book_releases(book) when is_map(book) do
    case List.wrap(book["releases"]) do
      [] ->
        [build_result(book, nil, nil)]

      releases ->
        releases
        |> Enum.with_index()
        |> Enum.map(fn {release, idx} -> build_result(book, release, nil, idx) end)
    end
  end

  defp hydrate_books(_client, []), do: {:ok, []}

  defp hydrate_books(client, book_ids) do
    outcomes =
      book_ids
      |> Task.async_stream(
        fn book_id -> fetch_book_with_client(client, book_id) end,
        max_concurrency: 5,
        timeout: 15_000,
        on_timeout: :kill_task
      )
      |> Enum.to_list()

    results =
      Enum.flat_map(outcomes, fn
        {:ok, {:ok, release_results}} -> release_results
        _ -> []
      end)

    if results == [] do
      case Enum.find_value(outcomes, fn
             {:ok, {:error, reason}} -> reason
             {:exit, reason} -> {:request_failed, reason}
             _ -> nil
           end) do
        nil -> {:ok, []}
        error_reason -> {:error, error_reason}
      end
    else
      {:ok, results}
    end
  end

  defp fetch_book_with_client(client, book_id) do
    case client |> Req.get(url: "/books/:id", path_params: [id: book_id]) |> handle_response() do
      {:ok, body} when is_map(body) -> {:ok, parse_book_releases(body)}
      {:ok, _} -> {:ok, []}
      {:error, reason} -> {:error, reason}
    end
  end

  defp req_client(opts) do
    with {:ok, key} <- fetch_api_key(opts) do
      client =
        Req.new(
          base_url: @base_url,
          headers: [{"user-agent", @user_agent}, {"x-api-key", key}],
          receive_timeout: @default_timeout_ms,
          retry: false
        )
        |> ReqSSRF.attach()
        |> Req.merge(configured_req_opts())
        |> Req.merge(Keyword.get(opts, :req_opts, []))

      {:ok, client}
    end
  end

  defp handle_search_response(resp) do
    case handle_response(resp) do
      {:ok, results} when is_list(results) -> {:ok, results}
      {:ok, _} -> {:ok, []}
      {:error, reason} -> {:error, reason}
    end
  end

  defp handle_response({:ok, %Req.Response{status: 200, body: body}}), do: {:ok, body}

  defp handle_response({:ok, %Req.Response{status: status}}) when status in [401, 403],
    do: {:error, :invalid_api_key}

  defp handle_response({:ok, %Req.Response{status: 404}}), do: {:error, :not_found}
  defp handle_response({:ok, %Req.Response{status: 429}}), do: {:error, :rate_limited}
  defp handle_response({:ok, %Req.Response{status: status}}), do: {:error, {:http_error, status}}
  defp handle_response({:error, reason}), do: {:error, {:request_failed, reason}}

  defp build_result(book, release, asin, release_idx \\ nil) do
    release = if is_map(release), do: release, else: %{}
    book_id = blank_to_nil(book["id"])
    release_id = blank_to_nil(release["id"])
    series = parse_most_specific_series(book["series"])

    authors = extract_people_by_role(book["people"], "Author")
    narrators = extract_people_by_role(release["people"], "Narrator")
    title = blank_to_nil(release["title"]) || blank_to_nil(book["title"])
    subtitle = blank_to_nil(release["subtitle"]) || blank_to_nil(book["subtitle"])
    published_year = parse_year(release["releaseDate"]) || parse_year(book["copyright"])
    publisher = extract_publisher(release["publishers"])
    language = extract_name(release["language"]) || extract_name(book["originalLanguage"])
    isbn = blank_to_nil(release["isbn"])
    disambiguation = blank_to_nil(release["disambiguation"])
    runtime_length_min = parse_duration_minutes(release["duration"])

    cover_url =
      extract_cover_url(release["coverImage"], release["images"]) ||
        extract_cover_url(book["coverImage"], book["images"])

    resolved_asin = asin || extract_audible_asin(release["external"])

    candidate_id =
      release_id ||
        (book_id &&
           if(is_integer(release_idx),
             do: "book-#{book_id}-#{release_idx}",
             else: "book-#{book_id}"
           )) ||
        resolved_asin ||
        "match-#{:erlang.phash2({title, authors, narrators, release_idx})}"

    %Result{
      id: candidate_id,
      book_id: book_id,
      release_id: release_id,
      asin: resolved_asin,
      isbn: isbn,
      title: title,
      subtitle: subtitle,
      authors: authors,
      narrators: narrators,
      description: blank_to_nil(book["description"]),
      published_year: published_year,
      publisher: publisher,
      language: language,
      disambiguation: disambiguation,
      genres: extract_genres(book["genres"]),
      cover_url: cover_url,
      runtime_length_min: runtime_length_min,
      series: series
    }
  end

  defp rank_book_summaries(summaries, query_title, query_author) do
    norm_title = normalize_match_text(query_title)
    norm_author = normalize_match_text(query_author)

    summaries
    |> Enum.with_index()
    |> Enum.sort_by(fn {summary, idx} ->
      {-book_summary_score(summary, norm_title, norm_author), idx}
    end)
    |> Enum.map(&elem(&1, 0))
  end

  defp book_summary_score(summary, norm_title, norm_author) when is_map(summary) do
    book_title = normalize_match_text(summary["title"])
    authors = summary |> Map.get("people") |> extract_people_by_role("Author")
    release_count = if is_integer(summary["releaseCount"]), do: summary["releaseCount"], else: 0

    title_score =
      cond do
        norm_title == "" or book_title == "" -> 0
        book_title == norm_title -> 100
        String.starts_with?(book_title, norm_title) -> 45
        String.contains?(book_title, norm_title) -> 20
        true -> 0
      end

    author_score =
      if norm_author != "" and
           Enum.any?(authors, fn a ->
             norm_a = normalize_match_text(a)

             norm_a != "" and
               (norm_a == norm_author or String.contains?(norm_a, norm_author) or
                  String.contains?(norm_author, norm_a))
           end) do
        60
      else
        0
      end

    release_score = if release_count <= 0, do: -50, else: min(release_count, 10) * 6
    cover_score = if is_map(summary["image"]), do: 5, else: 0

    title_score + author_score + release_score + cover_score
  end

  defp book_summary_score(_, _, _), do: -100

  defp normalize_match_text(nil), do: ""

  defp normalize_match_text(text) when is_binary(text) do
    text
    |> String.downcase()
    |> String.replace(~r/[^\p{L}\p{N}\s]+/u, " ")
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end

  defp normalize_match_text(_), do: ""

  defp extract_people_by_role(people, role_name) when is_list(people) do
    target = String.downcase(role_name)

    people
    |> Enum.filter(fn
      %{"role" => %{"name" => name}} -> String.downcase(to_string(name)) == target
      _ -> false
    end)
    |> Enum.map(fn
      %{"person" => %{"name" => name}} when is_binary(name) -> String.trim(name)
      _ -> ""
    end)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp extract_people_by_role(_, _), do: []

  defp extract_publisher(publishers) when is_list(publishers) do
    publishers
    |> Enum.map(fn
      %{"creditedName" => name} when is_binary(name) -> blank_to_nil(name)
      %{"name" => name} when is_binary(name) -> blank_to_nil(name)
      _ -> nil
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> case do
      [] -> nil
      names -> Enum.join(names, ", ")
    end
  end

  defp extract_publisher(_), do: nil

  defp extract_genres(genres) when is_list(genres) do
    genres
    |> Enum.map(fn
      %{"title" => title} when is_binary(title) -> String.trim(title)
      %{"name" => name} when is_binary(name) -> String.trim(name)
      title when is_binary(title) -> String.trim(title)
      _ -> ""
    end)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp extract_genres(_), do: []

  defp extract_cover_url(cover_image, images) do
    image_source_url(cover_image) ||
      (is_list(images) && Enum.find_value(images, &image_source_url/1)) ||
      nil
  end

  defp image_source_url(%{"sourceUrl" => url}) when is_binary(url) do
    valid_http_url(url)
  end

  defp image_source_url(%{"url" => url}) when is_binary(url) do
    case valid_http_url(url) do
      nil ->
        nil

      clean ->
        if String.contains?(clean, "/source.") do
          clean
        else
          "#{String.trim_trailing(clean, "/")}/source.jpg:book"
        end
    end
  end

  defp image_source_url(_), do: nil

  defp valid_http_url(url) do
    with clean when is_binary(clean) <- blank_to_nil(url),
         %URI{scheme: scheme, host: host}
         when scheme in ["http", "https"] and is_binary(host) and host != "" <- URI.parse(clean) do
      clean
    else
      _ -> nil
    end
  end

  defp extract_audible_asin(external) when is_list(external) do
    Enum.find_value(external, fn
      %{"category" => %{"title" => title}, "itemId" => item_id}
      when is_binary(title) and is_binary(item_id) ->
        if String.downcase(title) == "audible", do: blank_to_nil(item_id)

      _ ->
        nil
    end)
  end

  defp extract_audible_asin(_), do: nil

  defp parse_most_specific_series(series) when is_list(series) do
    series
    |> Enum.with_index()
    |> Enum.map(fn
      {entry, idx} when is_map(entry) ->
        title = get_in(entry, ["series", "title"]) || entry["title"]
        raw_pos = get_in(entry, ["position", "label"]) || entry["ordinal"]

        position =
          case blank_to_nil(to_string_or_nil(raw_pos)) do
            "0" -> nil
            pos -> pos
          end

        sort_key =
          case get_in(entry, ["position", "sortKey"]) do
            num when is_number(num) and num > 0 -> num * 1.0
            _ -> nil
          end

        book_count =
          case get_in(entry, ["series", "bookCount"]) do
            count when is_integer(count) and count > 0 -> count
            _ -> nil
          end

        description = blank_to_nil(get_in(entry, ["series", "description"]))

        case {blank_to_nil(title), position} do
          {name, pos} when is_binary(name) and is_binary(pos) ->
            {book_count || 1_000_000, idx,
             %{name: name, position: pos, sort_key: sort_key, description: description}}

          _ ->
            nil
        end

      _ ->
        nil
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.sort_by(fn {count, idx, _series} -> {count, idx} end)
    |> case do
      [{_count, _idx, most_specific} | _] -> most_specific
      [] -> nil
    end
  end

  defp parse_most_specific_series(_), do: nil

  defp parse_duration_minutes(duration) when is_binary(duration) do
    case String.split(String.trim(duration), ":") do
      [h_str, m_str | rest] when length(rest) <= 1 ->
        with {hours, ""} when hours >= 0 <- Integer.parse(h_str),
             {mins, ""} when mins in 0..59 <- Integer.parse(m_str),
             total when total > 0 <- hours * 60 + mins do
          total
        else
          _ -> nil
        end

      _ ->
        nil
    end
  end

  defp parse_duration_minutes(_), do: nil

  defp parse_year(year) when is_integer(year) and year in 1..9999, do: year

  defp parse_year(value) when is_binary(value) do
    case Regex.run(~r/\b(\d{4})\b/, value) do
      [_, year_str] ->
        year = String.to_integer(year_str)
        if year in 1..9999, do: year

      _ ->
        nil
    end
  end

  defp parse_year(_), do: nil

  defp extract_name(%{"name" => name}) when is_binary(name), do: blank_to_nil(name)
  defp extract_name(name) when is_binary(name), do: blank_to_nil(name)
  defp extract_name(_), do: nil

  defp fetch_api_key(opts) do
    raw =
      if Keyword.has_key?(opts, :api_key) do
        Keyword.get(opts, :api_key)
      else
        Application.get_env(:sonnet, Sonnet.Metadata, [])
        |> Keyword.get(:api_key)
      end

    case blank_to_nil(raw) do
      nil -> {:error, :missing_api_key}
      key -> {:ok, key}
    end
  end

  defp configured_req_opts do
    Application.get_env(:sonnet, Sonnet.Metadata, [])
    |> Keyword.get(:req_opts, [])
  end

  defp to_string_or_nil(nil), do: nil
  defp to_string_or_nil(val) when is_binary(val), do: val
  defp to_string_or_nil(val) when is_integer(val), do: Integer.to_string(val)

  defp to_string_or_nil(val) when is_float(val) do
    if trunc(val) == val do
      Integer.to_string(trunc(val))
    else
      :erlang.float_to_binary(val, [:compact, decimals: 2])
    end
  end

  defp to_string_or_nil(_), do: nil

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(_), do: nil
end

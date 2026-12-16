defmodule Sonnet.Metadata.AudnexusClient do
  @moduledoc """
  Fetches detailed audiobook metadata for an Audible ASIN via the Audnexus API.
  """

  alias Sonnet.Metadata.AudibleClient
  alias Sonnet.Metadata.Result

  @base_url "https://api.audnex.us"
  @default_timeout_ms 10_000
  @asin_regex ~r/^[A-Z0-9]{8,14}$/

  @doc """
  Fetches and normalizes a single audiobook record by ASIN.
  """
  def fetch_book(asin, opts \\ [])

  def fetch_book(asin, opts) when is_binary(asin) do
    normalized_asin = asin |> String.trim() |> String.upcase()

    if Regex.match?(@asin_regex, normalized_asin) do
      region = AudibleClient.normalize_region(Keyword.get(opts, :region, "us"))
      url = "#{@base_url}/books/#{normalized_asin}"

      request_opts =
        [
          url: url,
          params: [region: region],
          receive_timeout: @default_timeout_ms,
          retry: false
        ]
        |> Keyword.merge(configured_req_opts())
        |> Keyword.merge(Keyword.get(opts, :req_opts, []))

      case Req.get(request_opts) do
        {:ok, %Req.Response{status: 200, body: body}} when is_map(body) ->
          {:ok, parse_result(body, normalized_asin, region)}

        {:ok, %Req.Response{status: 404}} ->
          {:error, :not_found}

        {:ok, %Req.Response{status: 429}} ->
          {:error, :rate_limited}

        {:ok, %Req.Response{status: status}} ->
          {:error, {:http_error, status}}

        {:error, reason} ->
          {:error, {:request_failed, reason}}
      end
    else
      {:error, :invalid_asin}
    end
  end

  def fetch_book(_asin, _opts), do: {:error, :invalid_asin}

  @doc false
  def parse_result(body, fallback_asin, region) when is_map(body) do
    %Result{
      asin: blank_to_nil(body["asin"]) || fallback_asin,
      isbn: blank_to_nil(body["isbn"]),
      title: blank_to_nil(body["title"]),
      subtitle: blank_to_nil(body["subtitle"]),
      authors: extract_names(body["authors"]),
      narrators: extract_names(body["narrators"]),
      description: extract_description(body),
      published_year: parse_year(body["releaseDate"]),
      publisher: blank_to_nil(body["publisherName"]),
      language: normalize_language(body["language"]),
      genres: extract_genres(body["genres"]),
      cover_url: blank_to_nil(body["image"]),
      runtime_length_min: parse_positive_int(body["runtimeLengthMin"]),
      series_primary: parse_series(body["seriesPrimary"]),
      series_secondary: parse_series(body["seriesSecondary"]),
      region: region
    }
  end

  @doc false
  def strip_html(nil), do: nil

  def strip_html(text) when is_binary(text) do
    text
    |> String.replace(~r/<\s*br\s*\/?\s*>/i, "\n")
    |> String.replace(~r/<\/\s*(p|div|li)\s*>/i, "\n\n")
    |> String.replace(~r/<[^>]+>/, "")
    |> decode_html_entities()
    |> String.replace(~r/[ \t]+/, " ")
    |> String.replace(~r/[ \t]*\n[ \t]*/, "\n")
    |> String.replace(~r/\n{3,}/, "\n\n")
    |> String.trim()
    |> blank_to_nil()
  end

  def strip_html(_), do: nil

  defp extract_description(body) do
    strip_html(body["summary"]) || strip_html(body["description"])
  end

  defp decode_html_entities(text) do
    text
    |> String.replace("&nbsp;", " ")
    |> String.replace("&amp;", "&")
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&quot;", "\"")
    |> String.replace("&#39;", "'")
    |> String.replace("&apos;", "'")
    |> String.replace("&#x27;", "'")
    |> String.replace("&mdash;", "—")
    |> String.replace("&ndash;", "–")
    |> String.replace("&hellip;", "…")
  end

  defp extract_names(list) when is_list(list) do
    list
    |> Enum.map(fn
      %{"name" => name} when is_binary(name) -> String.trim(name)
      name when is_binary(name) -> String.trim(name)
      _ -> ""
    end)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp extract_names(_), do: []

  defp extract_genres(list) when is_list(list) do
    list
    |> Enum.map(fn
      %{"name" => name} when is_binary(name) -> String.trim(name)
      name when is_binary(name) -> String.trim(name)
      _ -> ""
    end)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp extract_genres(_), do: []

  defp parse_series(%{"name" => name} = series) when is_binary(name) do
    case blank_to_nil(name) do
      nil ->
        nil

      clean_name ->
        position =
          series["position"]
          |> case do
            pos when is_binary(pos) -> blank_to_nil(pos)
            pos when is_integer(pos) -> Integer.to_string(pos)
            pos when is_float(pos) -> :erlang.float_to_binary(pos, [:compact, decimals: 2])
            _ -> nil
          end

        %{name: clean_name, position: position}
    end
  end

  defp parse_series(_), do: nil

  defp parse_year(year) when is_integer(year) and year > 0 and year <= 9999, do: year

  defp parse_year(value) when is_binary(value) do
    case Regex.run(~r/\b(\d{4})\b/, String.trim(value)) do
      [_, year_str] ->
        case Integer.parse(year_str) do
          {year, ""} when year > 0 and year <= 9999 -> year
          _ -> nil
        end

      _ ->
        nil
    end
  end

  defp parse_year(_), do: nil

  defp parse_positive_int(val) when is_integer(val) and val > 0, do: val
  defp parse_positive_int(_), do: nil

  defp normalize_language(lang) when is_binary(lang) do
    case blank_to_nil(lang) do
      nil ->
        nil

      clean ->
        if clean == String.downcase(clean) do
          String.capitalize(clean)
        else
          clean
        end
    end
  end

  defp normalize_language(_), do: nil

  defp configured_req_opts do
    Application.get_env(:sonnet, Sonnet.Metadata, [])
    |> Keyword.get(:req_opts, [])
  end

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(_), do: nil
end

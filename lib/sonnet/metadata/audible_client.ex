defmodule Sonnet.Metadata.AudibleClient do
  @moduledoc """
  Searches Audible's public catalog endpoint to discover candidate audiobook ASINs.
  """

  @region_hosts %{
    "us" => "api.audible.com",
    "uk" => "api.audible.co.uk",
    "ca" => "api.audible.ca",
    "au" => "api.audible.com.au",
    "de" => "api.audible.de",
    "fr" => "api.audible.fr",
    "es" => "api.audible.es",
    "it" => "api.audible.it",
    "jp" => "api.audible.co.jp",
    "in" => "api.audible.in"
  }

  @regions [
    {"US", "us"},
    {"UK", "uk"},
    {"CA", "ca"},
    {"AU", "au"},
    {"DE", "de"},
    {"FR", "fr"},
    {"ES", "es"},
    {"IT", "it"},
    {"JP", "jp"},
    {"IN", "in"}
  ]

  @default_limit 8
  @default_timeout_ms 10_000

  def regions, do: @regions

  def normalize_region(region) when is_binary(region) do
    normalized = region |> String.trim() |> String.downcase()
    if Map.has_key?(@region_hosts, normalized), do: normalized, else: "us"
  end

  def normalize_region(_), do: "us"

  def host_for_region(region) do
    Map.fetch!(@region_hosts, normalize_region(region))
  end

  @doc """
  Searches the Audible catalog and returns `{:ok, [asin, ...]}` in relevance order.
  """
  def search(query, opts \\ []) when is_map(query) or is_list(query) do
    query = Map.new(query)
    region = normalize_region(Map.get(query, :region) || Map.get(query, "region"))
    limit = Map.get(query, :limit) || Map.get(query, "limit") || @default_limit

    title = blank_to_nil(Map.get(query, :title) || Map.get(query, "title"))
    author = blank_to_nil(Map.get(query, :author) || Map.get(query, "author"))
    keywords = blank_to_nil(Map.get(query, :keywords) || Map.get(query, "keywords"))

    if is_nil(title) and is_nil(author) and is_nil(keywords) do
      {:ok, []}
    else
      params =
        [
          num_results: limit,
          products_sort_by: "Relevance",
          title: title,
          author: author,
          keywords: keywords
        ]
        |> Enum.reject(fn {_k, v} -> is_nil(v) end)

      url = "https://#{host_for_region(region)}/1.0/catalog/products"

      request_opts =
        [
          url: url,
          params: params,
          receive_timeout: @default_timeout_ms,
          retry: false
        ]
        |> Keyword.merge(configured_req_opts())
        |> Keyword.merge(Keyword.get(opts, :req_opts, []))

      case Req.get(request_opts) do
        {:ok, %Req.Response{status: 200, body: %{"products" => products}}}
        when is_list(products) ->
          asins =
            products
            |> Enum.map(& &1["asin"])
            |> Enum.filter(&(is_binary(&1) and String.trim(&1) != ""))
            |> Enum.map(&String.trim/1)
            |> Enum.uniq()

          {:ok, asins}

        {:ok, %Req.Response{status: 200}} ->
          {:ok, []}

        {:ok, %Req.Response{status: 429}} ->
          {:error, :rate_limited}

        {:ok, %Req.Response{status: status}} ->
          {:error, {:http_error, status}}

        {:error, reason} ->
          {:error, {:request_failed, reason}}
      end
    end
  end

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

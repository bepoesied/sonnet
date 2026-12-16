defmodule Sonnet.Metadata.Result do
  @moduledoc """
  Normalized audiobook metadata returned by external lookup providers.
  """

  @type series_ref :: %{name: String.t(), position: String.t() | nil}

  @type t :: %__MODULE__{
          asin: String.t() | nil,
          isbn: String.t() | nil,
          title: String.t() | nil,
          subtitle: String.t() | nil,
          authors: [String.t()],
          narrators: [String.t()],
          description: String.t() | nil,
          published_year: integer() | nil,
          publisher: String.t() | nil,
          language: String.t() | nil,
          genres: [String.t()],
          cover_url: String.t() | nil,
          runtime_length_min: integer() | nil,
          series_primary: series_ref() | nil,
          series_secondary: series_ref() | nil,
          region: String.t()
        }

  defstruct [
    :asin,
    :isbn,
    :title,
    :subtitle,
    :description,
    :published_year,
    :publisher,
    :language,
    :cover_url,
    :runtime_length_min,
    :series_primary,
    :series_secondary,
    authors: [],
    narrators: [],
    genres: [],
    region: "us"
  ]

  @doc """
  Joins author names into a single display/storage string, or returns `nil` when empty.
  """
  def author(%__MODULE__{authors: []}), do: nil
  def author(%__MODULE__{authors: authors}), do: Enum.join(authors, ", ")

  @doc """
  Joins narrator names into a single display/storage string, or returns `nil` when empty.
  """
  def narrator(%__MODULE__{narrators: []}), do: nil
  def narrator(%__MODULE__{narrators: narrators}), do: Enum.join(narrators, ", ")
end

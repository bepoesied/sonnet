defmodule Sonnet.Metadata.Result do
  @moduledoc """
  Normalized audiobook metadata returned by AudiobookDB.
  """

  @type series_ref :: %{
          name: String.t(),
          position: String.t(),
          sort_key: number() | nil,
          description: String.t() | nil
        }

  @type t :: %__MODULE__{
          id: String.t() | nil,
          book_id: String.t() | nil,
          release_id: String.t() | nil,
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
          disambiguation: String.t() | nil,
          genres: [String.t()],
          cover_url: String.t() | nil,
          runtime_length_min: integer() | nil,
          series: series_ref() | nil
        }

  defstruct [
    :id,
    :book_id,
    :release_id,
    :asin,
    :isbn,
    :title,
    :subtitle,
    :description,
    :published_year,
    :publisher,
    :language,
    :disambiguation,
    :cover_url,
    :runtime_length_min,
    :series,
    authors: [],
    narrators: [],
    genres: []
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

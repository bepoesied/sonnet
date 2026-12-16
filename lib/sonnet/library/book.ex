defmodule Sonnet.Library.Book do
  use Ecto.Schema
  import Ecto.Changeset

  schema "books" do
    field :title, :string
    field :subtitle, :string
    field :author, :string
    field :narrator, :string
    field :description, :string
    field :published_year, :integer
    field :publisher, :string
    field :asin, :string
    field :isbn, :string
    field :language, :string
    field :genres, {:array, :string}, default: []
    field :cover_s3_key, :string
    field :is_completed, :boolean, virtual: true, default: false
    field :progress_percent, :integer, virtual: true, default: 0
    field :last_played_at, :utc_datetime, virtual: true
    field :location_label, :string, virtual: true

    has_many :chapters, Sonnet.Library.Chapter
    has_many :collection_items, Sonnet.Library.CollectionItem
    has_many :collections, through: [:collection_items, :collection]

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(book, attrs) do
    attrs = normalize_attrs(attrs)

    book
    |> cast(attrs, [
      :title,
      :subtitle,
      :author,
      :narrator,
      :description,
      :published_year,
      :publisher,
      :asin,
      :isbn,
      :language,
      :genres,
      :cover_s3_key
    ])
    |> validate_required([:title])
    |> validate_number(:published_year, greater_than: 0, less_than_or_equal_to: 9999)
  end

  defp normalize_attrs(attrs) when is_map(attrs) do
    attrs
    |> normalize_genres_attr()
    |> normalize_identifier_attr("asin", :asin)
    |> normalize_identifier_attr("isbn", :isbn)
  end

  defp normalize_attrs(attrs), do: attrs

  defp normalize_genres_attr(attrs) do
    cond do
      Map.has_key?(attrs, "genres") ->
        Map.put(attrs, "genres", parse_genres(attrs["genres"]))

      Map.has_key?(attrs, :genres) ->
        Map.put(attrs, :genres, parse_genres(attrs[:genres]))

      true ->
        attrs
    end
  end

  defp normalize_identifier_attr(attrs, string_key, atom_key) do
    cond do
      is_binary(attrs[string_key]) ->
        Map.put(attrs, string_key, trim_to_nil(attrs[string_key]))

      is_binary(attrs[atom_key]) ->
        Map.put(attrs, atom_key, trim_to_nil(attrs[atom_key]))

      true ->
        attrs
    end
  end

  def parse_genres(nil), do: []

  def parse_genres(genres) when is_binary(genres) do
    genres
    |> String.split([",", ";"], trim: true)
    |> parse_genres()
  end

  def parse_genres(genres) when is_list(genres) do
    genres
    |> Enum.map(fn
      genre when is_binary(genre) -> String.trim(genre)
      _ -> ""
    end)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  def parse_genres(_), do: []

  defp trim_to_nil(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end
end

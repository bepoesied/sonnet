defmodule Sonnet.Library.CollectionSummary do
  @moduledoc """
  Hydrated read model for a collection with computed hierarchy, artwork,
  progress, and item metadata.

  Separating this struct from the `Sonnet.Library.Collection` Ecto schema
  ensures callers (serializers, shelf sorting, and UI cards) cannot silently
  read unhydrated virtual defaults from a bare database row.
  """

  alias Sonnet.Library.Collection

  @enforce_keys [
    :id,
    :name,
    :item_count,
    :book_count,
    :completed_count,
    :is_completed,
    :preview_cover_s3_keys,
    :parent_collection_ids
  ]

  defstruct [
    :id,
    :name,
    :description,
    :cover_s3_key,
    :inserted_at,
    :updated_at,
    :record,
    :item_count,
    :book_count,
    :completed_count,
    :is_completed,
    :fallback_cover_s3_key,
    :preview_cover_s3_keys,
    :author,
    :parent_collection_ids,
    :last_played_at,
    :next_book_id,
    :next_book,
    collection_items: []
  ]

  @type t :: %__MODULE__{
          id: integer(),
          name: String.t(),
          description: String.t() | nil,
          cover_s3_key: String.t() | nil,
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil,
          record: Collection.t() | nil,
          item_count: non_neg_integer(),
          book_count: non_neg_integer(),
          completed_count: non_neg_integer(),
          is_completed: boolean(),
          fallback_cover_s3_key: String.t() | nil,
          preview_cover_s3_keys: [String.t()],
          author: String.t() | nil,
          parent_collection_ids: [integer()],
          last_played_at: DateTime.t() | nil,
          next_book_id: integer() | nil,
          next_book: term(),
          collection_items: list()
        }

  def from_collection(%Collection{} = collection, attrs) when is_map(attrs) do
    struct!(
      __MODULE__,
      Map.merge(attrs, %{
        id: collection.id,
        name: collection.name,
        description: collection.description,
        cover_s3_key: collection.cover_s3_key,
        inserted_at: collection.inserted_at,
        updated_at: collection.updated_at,
        record: collection
      })
    )
  end

  def top_level?(%__MODULE__{parent_collection_ids: []}), do: true
  def top_level?(%__MODULE__{parent_collection_ids: [_ | _]}), do: false

  def custom_cover_s3_key(%__MODULE__{cover_s3_key: key}) when is_binary(key) and key != "",
    do: key

  def custom_cover_s3_key(%__MODULE__{}), do: nil

  def effective_cover_s3_key(%__MODULE__{} = summary) do
    custom_cover_s3_key(summary) ||
      case summary.fallback_cover_s3_key do
        key when is_binary(key) and key != "" -> key
        _ -> nil
      end
  end
end

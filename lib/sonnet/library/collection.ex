defmodule Sonnet.Library.Collection do
  use Ecto.Schema
  import Ecto.Changeset

  schema "collections" do
    field :name, :string
    field :description, :string
    field :cover_s3_key, :string

    field :item_count, :integer, virtual: true, default: 0
    field :book_count, :integer, virtual: true, default: 0
    field :completed_count, :integer, virtual: true, default: 0
    field :is_completed, :boolean, virtual: true, default: false
    field :fallback_cover_s3_key, :string, virtual: true
    field :preview_cover_s3_keys, {:array, :string}, virtual: true, default: []
    field :author, :string, virtual: true

    has_many :collection_items, Sonnet.Library.CollectionItem, foreign_key: :collection_id

    has_many :parent_collection_items, Sonnet.Library.CollectionItem,
      foreign_key: :child_collection_id

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(collection, attrs) do
    collection
    |> cast(attrs, [:name, :description, :cover_s3_key])
    |> update_change(:name, &String.trim/1)
    |> validate_required([:name])
    |> unique_constraint(:name, name: :collections_lower_name_index)
  end

  def effective_cover_s3_key(%__MODULE__{cover_s3_key: key}) when is_binary(key) and key != "",
    do: key

  def effective_cover_s3_key(%__MODULE__{fallback_cover_s3_key: key})
      when is_binary(key) and key != "",
      do: key

  def effective_cover_s3_key(_), do: nil
end

defmodule Sonnet.Library.Collection do
  use Ecto.Schema
  import Ecto.Changeset

  schema "collections" do
    field :name, :string
    field :description, :string
    field :cover_s3_key, :string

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

  def custom_cover_s3_key(%__MODULE__{cover_s3_key: key}) when is_binary(key) and key != "",
    do: key

  def custom_cover_s3_key(_), do: nil
end

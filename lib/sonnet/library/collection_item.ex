defmodule Sonnet.Library.CollectionItem do
  use Ecto.Schema
  import Ecto.Changeset

  schema "collection_items" do
    field :position, :integer, default: 0
    field :sequence, :string
    field :sort_order, :float

    belongs_to :collection, Sonnet.Library.Collection
    belongs_to :child_collection, Sonnet.Library.Collection
    belongs_to :book, Sonnet.Library.Book

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(item, attrs) do
    item
    |> cast(attrs, [
      :collection_id,
      :child_collection_id,
      :book_id,
      :position,
      :sequence,
      :sort_order
    ])
    |> normalize_sequence()
    |> maybe_compute_sort_order()
    |> validate_required([:collection_id, :position])
    |> validate_number(:position, greater_than_or_equal_to: 0)
    |> validate_single_target()
    |> validate_no_self_nesting()
    |> foreign_key_constraint(:collection_id)
    |> foreign_key_constraint(:child_collection_id)
    |> foreign_key_constraint(:book_id)
    |> check_constraint(:child_collection_id,
      name: :collection_items_single_target,
      message: "must reference either a collection or a book, not both"
    )
    |> check_constraint(:child_collection_id,
      name: :collection_items_no_self_nesting,
      message: "cannot nest a collection inside itself"
    )
    |> unique_constraint(:child_collection_id,
      name: :collection_items_collection_id_child_collection_id_index,
      message: "collection is already in this collection"
    )
    |> unique_constraint(:book_id,
      name: :collection_items_collection_id_book_id_index,
      message: "book is already in this collection"
    )
  end

  @doc """
  Parses a display sequence string (such as `"1"`, `"2.5"`, `"0.5"`, `"Book 3"`,
  or `"1-3"`) into a numeric sort key.
  """
  def parse_sort_order(nil), do: nil
  def parse_sort_order(value) when is_number(value), do: value * 1.0

  def parse_sort_order(value) when is_binary(value) do
    case Regex.run(~r/-?\d+(?:\.\d+)?/, String.trim(value)) do
      [number_str] ->
        case Float.parse(number_str) do
          {num, ""} -> num
          _ -> nil
        end

      _ ->
        nil
    end
  end

  def parse_sort_order(_), do: nil

  defp normalize_sequence(changeset) do
    case get_change(changeset, :sequence) do
      value when is_binary(value) ->
        case String.trim(value) do
          "" -> put_change(changeset, :sequence, nil)
          trimmed -> put_change(changeset, :sequence, trimmed)
        end

      _ ->
        changeset
    end
  end

  defp maybe_compute_sort_order(changeset) do
    cond do
      Map.has_key?(changeset.changes, :sort_order) ->
        changeset

      Map.has_key?(changeset.changes, :sequence) ->
        put_change(changeset, :sort_order, parse_sort_order(get_field(changeset, :sequence)))

      is_nil(get_field(changeset, :sort_order)) and not is_nil(get_field(changeset, :sequence)) ->
        put_change(changeset, :sort_order, parse_sort_order(get_field(changeset, :sequence)))

      true ->
        changeset
    end
  end

  defp validate_single_target(changeset) do
    child_id = get_field(changeset, :child_collection_id)
    book_id = get_field(changeset, :book_id)

    cond do
      is_nil(child_id) and is_nil(book_id) ->
        add_error(changeset, :book_id, "must specify either a collection or a book")

      not is_nil(child_id) and not is_nil(book_id) ->
        add_error(changeset, :book_id, "cannot specify both a collection and a book")

      true ->
        changeset
    end
  end

  defp validate_no_self_nesting(changeset) do
    parent_id = get_field(changeset, :collection_id)
    child_id = get_field(changeset, :child_collection_id)

    if not is_nil(parent_id) and parent_id == child_id do
      add_error(changeset, :child_collection_id, "cannot nest a collection inside itself")
    else
      changeset
    end
  end
end

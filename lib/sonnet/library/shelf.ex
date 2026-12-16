defmodule Sonnet.Library.Shelf do
  @moduledoc false

  import Ecto.Query, warn: false

  alias Sonnet.Library.Book
  alias Sonnet.Library.Books
  alias Sonnet.Library.CollectionItem
  alias Sonnet.Library.Collections
  alias Sonnet.Library.CollectionSummary
  alias Sonnet.Library.Progress
  alias Sonnet.Repo

  def list_shelf_items(user_id, sort \\ :alpha_asc) do
    grouped_book_ids =
      from(ci in CollectionItem, where: not is_nil(ci.book_id), select: ci.book_id)
      |> Repo.all()
      |> MapSet.new()

    top_collections =
      user_id
      |> Collections.list_collections()
      |> Enum.filter(&CollectionSummary.top_level?/1)

    standalone_books =
      user_id
      |> Books.list_books()
      |> Enum.reject(&MapSet.member?(grouped_book_ids, &1.id))

    items =
      Enum.map(top_collections, &{:collection, &1}) ++
        Enum.map(standalone_books, &{:book, &1})

    sort_shelf_items(items, sort)
  end

  def search_shelf_items(user_id, term) do
    trimmed = String.trim(term || "")

    if trimmed == "" do
      list_shelf_items(user_id)
    else
      downcased = String.downcase(trimmed)

      matching_collections =
        user_id
        |> Collections.list_collections()
        |> Enum.filter(&String.contains?(String.downcase(&1.name), downcased))
        |> Enum.map(&{:collection, &1})

      matching_books =
        user_id
        |> Books.search_books(trimmed)
        |> Progress.attach_book_progress_percents(user_id)
        |> Collections.attach_book_location_labels()
        |> Enum.map(&{:book, &1})

      matching_collections ++ matching_books
    end
  end

  defp sort_shelf_items(items, sort) do
    case sort do
      :alpha_asc ->
        Enum.sort_by(items, &alpha_sort_key(item_name(&1)))

      :alpha_desc ->
        Enum.sort_by(items, &alpha_sort_key(item_name(&1)), :desc)

      :author ->
        Enum.sort_by(items, fn item ->
          author = item_author(item)

          {if(is_nil(author), do: 1, else: 0), String.downcase(author || ""),
           alpha_sort_key(item_name(item))}
        end)

      :recent_added ->
        Enum.sort_by(items, fn {type, struct} ->
          case struct.inserted_at do
            %DateTime{} = dt ->
              {0, -DateTime.to_unix(dt), alpha_sort_key(item_name({type, struct}))}

            _ ->
              {1, 0, alpha_sort_key(item_name({type, struct}))}
          end
        end)

      :recent_played ->
        Enum.sort_by(items, fn {type, struct} ->
          rank =
            case struct.last_played_at do
              %DateTime{} = dt -> {0, -DateTime.to_unix(dt)}
              _ -> {1, 0}
            end

          {rank, alpha_sort_key(item_name({type, struct}))}
        end)

      _ ->
        Enum.sort_by(items, &alpha_sort_key(item_name(&1)))
    end
  end

  defp item_name({:collection, %CollectionSummary{name: name}}), do: name || ""
  defp item_name({:book, %Book{title: title}}), do: title || ""

  defp item_author({:collection, %CollectionSummary{author: author}}), do: author
  defp item_author({:book, %Book{author: author}}), do: author

  defp alpha_sort_key(name) when is_binary(name) do
    name
    |> String.trim()
    |> String.downcase()
    |> String.replace(~r/^(the|a|an)\s+/u, "")
  end

  defp alpha_sort_key(_), do: ""
end

defmodule SonnetWeb.API.CollectionController do
  use SonnetWeb, :controller

  import SonnetWeb.Params, only: [parse_id: 1]

  alias Sonnet.Library
  alias SonnetWeb.BookSerializer

  def index(conn, _params) do
    user = conn.assigns.current_scope.user
    collections = Library.list_collections(user.id)

    json(conn, Enum.map(collections, &BookSerializer.collection_summary/1))
  end

  def show(conn, %{"id" => id}) do
    user = conn.assigns.current_scope.user

    with {:ok, collection_id} <- parse_id(id),
         collection when not is_nil(collection) <- Library.get_collection(collection_id, user.id) do
      json(conn, BookSerializer.collection_detail(collection))
    else
      :error -> error(conn, :bad_request, "Invalid collection ID")
      nil -> error(conn, :not_found, "Collection not found")
    end
  end

  def complete(conn, %{"id" => id}) do
    user = conn.assigns.current_scope.user

    with {:ok, collection_id} <- parse_id(id),
         true <- Library.collection_exists?(collection_id),
         :ok <- Library.mark_collection_complete(user.id, collection_id) do
      send_resp(conn, :no_content, "")
    else
      :error -> error(conn, :bad_request, "Invalid collection ID")
      false -> error(conn, :not_found, "Collection not found")
    end
  end

  def incomplete(conn, %{"id" => id}) do
    user = conn.assigns.current_scope.user

    with {:ok, collection_id} <- parse_id(id),
         true <- Library.collection_exists?(collection_id),
         :ok <- Library.mark_collection_incomplete(user.id, collection_id) do
      send_resp(conn, :no_content, "")
    else
      :error -> error(conn, :bad_request, "Invalid collection ID")
      false -> error(conn, :not_found, "Collection not found")
    end
  end

  defp error(conn, status, message) do
    conn
    |> put_status(status)
    |> json(%{error: message})
  end
end

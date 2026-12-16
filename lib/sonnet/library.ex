defmodule Sonnet.Library do
  @moduledoc """
  Public boundary for audiobooks, nested collections, listening progress, and shelf browsing.
  """

  alias Sonnet.Library.Books
  alias Sonnet.Library.Collections
  alias Sonnet.Library.Progress
  alias Sonnet.Library.Shelf

  @topic "library"

  def subscribe do
    Phoenix.PubSub.subscribe(Sonnet.PubSub, @topic)
  end

  def broadcast_books_updated do
    Phoenix.PubSub.broadcast(Sonnet.PubSub, @topic, :books_updated)
  end

  def presigned_url(nil), do: nil

  def presigned_url(s3_key) do
    Sonnet.Storage.presigned_get_url(s3_key)
  end

  # Books & Media Assets
  defdelegate create_media_asset!(s3_key), to: Books
  defdelegate s3_key_referenced?(s3_key), to: Books
  defdelegate create_book_with_chapters(chapters_data, book_metadata, opts \\ []), to: Books
  defdelegate list_books(user_id \\ nil), to: Books
  defdelegate search_books(user_id, term), to: Books
  defdelegate get_book_with_status(id, user_id), to: Books
  defdelegate get_book!(id), to: Books
  defdelegate get_book(id), to: Books
  defdelegate update_book(id, attrs), to: Books
  defdelegate apply_book_metadata(id, attrs, series \\ nil), to: Books
  defdelegate delete_book(id), to: Books

  # Listening Progress & Completion
  defdelegate get_listen_progress(user_id, book_id), to: Progress

  defdelegate save_listen_progress(
                user_id,
                book_id,
                chapter_id,
                offset_ms,
                is_completed \\ nil,
                updated_at \\ nil
              ),
              to: Progress

  defdelegate mark_book_complete(user_id, book_id, chapter_id), to: Progress
  defdelegate mark_book_incomplete(user_id, book_id), to: Progress
  defdelegate clear_listen_progress(user_id, book_id), to: Progress
  defdelegate mark_collection_complete(user_id, collection_id), to: Progress
  defdelegate mark_collection_incomplete(user_id, collection_id), to: Progress
  defdelegate list_continue_listening(user_id), to: Progress

  # Collections
  defdelegate list_all_collections_options(), to: Collections
  defdelegate list_collections(user_id \\ nil), to: Collections
  defdelegate collection_exists?(id), to: Collections
  defdelegate get_collection(id, user_id \\ nil), to: Collections
  defdelegate get_collection!(id, user_id \\ nil), to: Collections
  defdelegate find_or_create_collection(name), to: Collections
  defdelegate create_collection(attrs), to: Collections
  defdelegate update_collection(id, attrs), to: Collections
  defdelegate delete_collection(id), to: Collections

  defdelegate add_collection_to_collection(parent_collection_id, child_collection_id, opts \\ []),
    to: Collections

  defdelegate add_book_to_collection(collection_id, book_id, opts \\ []), to: Collections

  defdelegate update_collection_item(item_id, attrs), to: Collections
  defdelegate remove_collection_item(item_id), to: Collections
  defdelegate reorder_collection_items(collection_id, ordered_item_ids), to: Collections
  defdelegate collection_breadcrumbs(collection_id, trail_ids \\ []), to: Collections
  defdelegate ancestor_collection_ids(collection_id), to: Collections
  defdelegate descendant_book_ids(collection_id), to: Collections

  # Shelf Browsing & Search
  defdelegate list_shelf_items(user_id, sort \\ :alpha_asc), to: Shelf
  defdelegate search_shelf_items(user_id, term), to: Shelf
end

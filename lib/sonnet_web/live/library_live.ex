defmodule SonnetWeb.LibraryLive do
  use SonnetWeb, :live_view

  alias Sonnet.Accounts.Scope
  alias Sonnet.Library

  @management_events ~w(
    delete_book
    delete_collection
  )

  @sort_options [
    {"A → Z", "alpha_asc"},
    {"Z → A", "alpha_desc"},
    {"Author", "author"},
    {"Recently Added", "recent_added"},
    {"Recently Played", "recent_played"}
  ]

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Library.subscribe()

    socket =
      socket
      |> assign(:can_manage_library, Scope.can_manage_library?(socket.assigns.current_scope))
      |> assign(:search, "")
      |> assign(:search_form, to_form(%{"term" => ""}))
      |> assign(:sort, :alpha_asc)
      |> assign(:sort_form, to_form(%{"sort" => "alpha_asc"}))
      |> assign(:page_title, "Library")
      |> assign(:sort_options, @sort_options)
      |> reload_shelf()
      |> attach_hook(:authorize_library_management, :handle_event, &authorize_event/3)

    {:ok, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="container mx-auto pb-16">
        <div class="flex flex-wrap items-center justify-between gap-4 px-2 pt-8 pb-6">
          <div class="flex items-center gap-4">
            <h1 class="text-4xl font-bold tracking-tight">Library</h1>

            <div :if={@can_manage_library} class="dropdown">
              <div
                tabindex="0"
                role="button"
                id="library-add-menu-btn"
                class="btn btn-primary btn-circle shadow-md hover:scale-105 transition-transform"
                title="Add to Library"
                aria-label="Add to Library"
              >
                <.icon name="hero-plus" class="size-6" />
              </div>
              <ul
                tabindex="0"
                class="dropdown-content menu bg-base-100 rounded-box z-30 mt-2 w-52 p-2 shadow-xl border border-base-content/10"
              >
                <li>
                  <.link id="upload-book-link" navigate={~p"/upload"}>
                    <.icon name="hero-arrow-up-tray" class="size-4" /> Upload Book
                  </.link>
                </li>
                <li>
                  <.link id="new-collection-menu-btn" navigate={~p"/library/collections/new"}>
                    <.icon name="hero-squares-2x2" class="size-4" /> New Collection
                  </.link>
                </li>
                <li>
                  <.link id="metadata-backfill-link" navigate={~p"/library/metadata"}>
                    <.icon name="hero-magnifying-glass" class="size-4" /> Match Metadata
                  </.link>
                </li>
              </ul>
            </div>
          </div>

          <div class="flex flex-wrap items-center gap-3 w-full sm:w-auto">
            <.form
              for={@search_form}
              id="library-search-form"
              phx-change="search"
              phx-submit="search"
              class="flex-1 sm:w-64"
            >
              <label class="input w-full">
                <.icon name="hero-magnifying-glass" class="size-4 opacity-50 shrink-0" />
                <input
                  id="library-search-input"
                  type="search"
                  placeholder="Search library..."
                  value={@search_form[:term].value}
                  phx-debounce="250"
                  name={@search_form[:term].name}
                  class="grow"
                />
              </label>
            </.form>

            <.form
              :if={@search == ""}
              for={@sort_form}
              id="library-sort-form"
              phx-change="sort"
            >
              <select
                id="library-sort-select"
                name="sort"
                aria-label="Sort library"
                class="select select-bordered"
              >
                <option
                  :for={{label, value} <- @sort_options}
                  value={value}
                  selected={@sort_form[:sort].value == value}
                >
                  {label}
                </option>
              </select>
            </.form>
          </div>
        </div>

        <.continue_listening_strip :if={@search == ""} books={@continue_listening} />

        <div :if={@search != "" || @continue_listening != []} class="px-2 mb-3">
          <h2 class="text-xs font-bold uppercase tracking-wider opacity-60">
            <%= if @search != "" do %>
              Search Results ({length(@shelf_items)})
            <% else %>
              All Items
            <% end %>
          </h2>
        </div>

        <div
          :if={@shelf_items == []}
          id="library-empty-state"
          class="mx-2 flex flex-col items-center justify-center py-20 text-center gap-3 bg-base-200/50 rounded-2xl"
        >
          <.icon name="hero-book-open" class="size-12 opacity-40" />
          <p class="font-medium opacity-70">
            {if @search != "", do: "No matching items found", else: "Your library is empty"}
          </p>
          <.link
            :if={@search == "" && @can_manage_library}
            navigate={~p"/upload"}
            class="btn btn-primary btn-sm mt-1"
          >
            Upload your first book
          </.link>
        </div>

        <div
          :if={@shelf_items != []}
          id="library-shelf"
          class="grid grid-cols-2 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5 xl:grid-cols-6 gap-x-4 gap-y-6 sm:gap-x-6 sm:gap-y-8 px-2"
        >
          <%= for item <- @shelf_items do %>
            <%= case item do %>
              <% {:collection, collection} -> %>
                <.collection_card
                  id={"shelf-collection-#{collection.id}"}
                  collection={collection}
                  can_manage={@can_manage_library}
                />
              <% {:book, book} -> %>
                <.book_card
                  id={"shelf-book-#{book.id}"}
                  book={book}
                  can_manage={@can_manage_library}
                />
            <% end %>
          <% end %>
        </div>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def handle_event("search", %{"term" => term}, socket) do
    term = String.trim(term)

    socket =
      socket
      |> assign(:search, term)
      |> assign(:search_form, to_form(%{"term" => term}))
      |> reload_shelf()

    {:noreply, socket}
  end

  @impl true
  def handle_event("sort", %{"sort" => sort_str}, socket) do
    sort_atom = parse_sort(sort_str)

    socket =
      socket
      |> assign(:sort, sort_atom)
      |> assign(:sort_form, to_form(%{"sort" => Atom.to_string(sort_atom)}))
      |> reload_shelf()

    {:noreply, socket}
  end

  @impl true
  def handle_event("remove_continue", %{"id" => id}, socket) do
    user_id = socket.assigns.current_scope.user.id

    with {:ok, book_id} <- parse_id(id) do
      :ok = Library.clear_listen_progress(user_id, book_id)
      {:noreply, reload_shelf(socket)}
    else
      _ -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("mark_complete", %{"id" => id}, socket) do
    user_id = socket.assigns.current_scope.user.id

    with {:ok, book_id} <- parse_id(id),
         book when not is_nil(book) <- Library.get_book(book_id),
         {:ok, chapter_id} <- progress_or_first_chapter_id(user_id, book),
         {:ok, _progress} <- Library.mark_book_complete(user_id, book_id, chapter_id) do
      {:noreply, reload_shelf(socket)}
    else
      {:error, :no_chapters} -> {:noreply, put_flash(socket, :error, "Book has no chapters")}
      _ -> {:noreply, put_flash(socket, :error, "Could not mark book complete")}
    end
  end

  @impl true
  def handle_event("mark_incomplete", %{"id" => id}, socket) do
    user_id = socket.assigns.current_scope.user.id

    with {:ok, book_id} <- parse_id(id),
         book when not is_nil(book) <- Library.get_book(book_id),
         {:ok, _progress} <- Library.mark_book_incomplete(user_id, book.id) do
      {:noreply, reload_shelf(socket)}
    else
      _ -> {:noreply, put_flash(socket, :error, "Could not mark book incomplete")}
    end
  end

  @impl true
  def handle_event("mark_collection_complete", %{"id" => id}, socket) do
    user_id = socket.assigns.current_scope.user.id

    with {:ok, collection_id} <- parse_id(id) do
      :ok = Library.mark_collection_complete(user_id, collection_id)
      {:noreply, reload_shelf(socket)}
    else
      _ -> {:noreply, put_flash(socket, :error, "Could not mark collection complete")}
    end
  end

  @impl true
  def handle_event("mark_collection_incomplete", %{"id" => id}, socket) do
    user_id = socket.assigns.current_scope.user.id

    with {:ok, collection_id} <- parse_id(id) do
      :ok = Library.mark_collection_incomplete(user_id, collection_id)
      {:noreply, reload_shelf(socket)}
    else
      _ -> {:noreply, put_flash(socket, :error, "Could not mark collection incomplete")}
    end
  end

  @impl true
  def handle_event("delete_book", %{"id" => id}, socket) do
    with {:ok, book_id} <- parse_id(id),
         {:ok, _book} <- Library.delete_book(book_id) do
      {:noreply,
       socket
       |> put_flash(:info, "Book deleted successfully")
       |> reload_shelf()}
    else
      _ -> {:noreply, put_flash(socket, :error, "Failed to delete book")}
    end
  end

  @impl true
  def handle_event("delete_collection", %{"id" => id}, socket) do
    with {:ok, collection_id} <- parse_id(id),
         {:ok, nil} <- Library.delete_collection(collection_id) do
      {:noreply,
       socket
       |> put_flash(:info, "Collection deleted")
       |> reload_shelf()}
    else
      _ -> {:noreply, put_flash(socket, :error, "Could not delete collection")}
    end
  end

  defp authorize_event(event, _params, socket) when event in @management_events do
    if Scope.can_manage_library?(socket.assigns.current_scope) do
      {:cont, socket}
    else
      {:halt, put_flash(socket, :error, "You do not have permission to modify books")}
    end
  end

  defp authorize_event(_event, _params, socket), do: {:cont, socket}

  @impl true
  def handle_info(:books_updated, socket) do
    {:noreply, reload_shelf(socket)}
  end

  defp reload_shelf(socket) do
    user_id = socket.assigns.current_scope.user.id
    term = socket.assigns.search

    shelf_items =
      if term == "",
        do: Library.list_shelf_items(user_id, socket.assigns.sort),
        else: Library.search_shelf_items(user_id, term)

    socket
    |> assign(:continue_listening, Library.list_continue_listening(user_id))
    |> assign(:shelf_items, shelf_items)
  end

  defp parse_sort("alpha_asc"), do: :alpha_asc
  defp parse_sort("alpha_desc"), do: :alpha_desc
  defp parse_sort("author"), do: :author
  defp parse_sort("recent_added"), do: :recent_added
  defp parse_sort("recent_played"), do: :recent_played
  defp parse_sort(_), do: :alpha_asc

  defp progress_or_first_chapter_id(user_id, book) do
    case Library.get_listen_progress(user_id, book.id) do
      nil -> first_chapter_id(book)
      progress -> {:ok, progress.chapter_id}
    end
  end

  defp first_chapter_id(book) do
    case List.first(book.chapters) do
      nil -> {:error, :no_chapters}
      chapter -> {:ok, chapter.id}
    end
  end

  defp parse_id(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer > 0 -> {:ok, integer}
      _ -> :error
    end
  end

  defp parse_id(value) when is_integer(value) and value > 0, do: {:ok, value}
  defp parse_id(_value), do: :error
end

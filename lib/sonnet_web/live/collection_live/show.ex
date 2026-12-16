defmodule SonnetWeb.CollectionLive.Show do
  use SonnetWeb, :live_view

  alias Sonnet.Accounts.Scope
  alias Sonnet.Library
  alias Sonnet.Library.Collection

  @management_events ~w(delete_collection delete_book)

  @impl true
  def mount(%{"id" => id} = params, _session, socket) do
    if connected?(socket), do: Library.subscribe()
    user_id = socket.assigns.current_scope.user.id
    trail_ids = parse_trail(params["path"])

    with {:ok, collection_id} <- parse_id(id),
         %Collection{} = collection <- Library.get_collection(collection_id, user_id) do
      breadcrumbs = Library.collection_breadcrumbs(collection.id, trail_ids)

      socket =
        socket
        |> assign(:can_manage_library, Scope.can_manage_library?(socket.assigns.current_scope))
        |> assign(:collection, collection)
        |> assign(:breadcrumbs, breadcrumbs)
        |> assign(:trail_ids, Enum.map(breadcrumbs, & &1.id))
        |> assign(:page_title, collection.name)
        |> attach_hook(:authorize_collection_management, :handle_event, &authorize_event/3)

      {:ok, socket}
    else
      _ ->
        {:ok,
         socket
         |> put_flash(:error, "Collection not found")
         |> push_navigate(to: ~p"/library")}
    end
  end

  @impl true
  def handle_params(params, _url, socket) do
    trail_ids = parse_trail(params["path"])

    socket =
      if trail_ids != [] do
        breadcrumbs = Library.collection_breadcrumbs(socket.assigns.collection.id, trail_ids)

        socket
        |> assign(:breadcrumbs, breadcrumbs)
        |> assign(:trail_ids, Enum.map(breadcrumbs, & &1.id))
      else
        socket
      end

    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    custom_cover =
      if is_binary(assigns.collection.cover_s3_key) and assigns.collection.cover_s3_key != "" do
        assigns.collection.cover_s3_key
      end

    preview_keys = assigns.collection.preview_cover_s3_keys || []
    pct = completion_percent(assigns.collection)
    child_path_param = Enum.join(assigns.trail_ids ++ [assigns.collection.id], ",")
    self_path = collection_path(assigns.collection.id, assigns.trail_ids)
    next_book = find_next_book(assigns.collection)

    assigns =
      assigns
      |> assign(:custom_cover, custom_cover)
      |> assign(:preview_keys, preview_keys)
      |> assign(:completion_percent, pct)
      |> assign(:child_path_param, child_path_param)
      |> assign(:self_path, self_path)
      |> assign(:next_book, next_book)

    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="container mx-auto pb-16 px-2">
        <div class="breadcrumbs text-sm pt-6 pb-4">
          <ul>
            <li>
              <.link
                id="breadcrumb-library"
                navigate={~p"/library"}
                class="opacity-70 hover:opacity-100"
              >
                Library
              </.link>
            </li>
            <li :for={{crumb, idx} <- Enum.with_index(@breadcrumbs)}>
              <.link
                id={"breadcrumb-collection-#{crumb.id}"}
                navigate={breadcrumb_path(crumb.id, @breadcrumbs, idx)}
                class="opacity-70 hover:opacity-100"
              >
                {crumb.name}
              </.link>
            </li>
            <li class="font-semibold">{@collection.name}</li>
          </ul>
        </div>

        <div class="flex flex-col md:flex-row gap-6 bg-base-200/70 rounded-2xl p-6 mb-8 border border-base-content/5">
          <div class="w-36 h-36 md:w-44 md:h-44 shrink-0 rounded-xl overflow-hidden bg-neutral shadow-lg mx-auto md:mx-0">
            <%= cond do %>
              <% @custom_cover -> %>
                <img
                  src={Library.presigned_url(@custom_cover)}
                  alt={@collection.name}
                  class="size-full object-cover"
                  crossorigin="anonymous"
                />
              <% @preview_keys != [] -> %>
                <div class="grid grid-cols-2 grid-rows-2 gap-0.5 size-full bg-base-300 p-0.5">
                  <%= for idx <- 0..3 do %>
                    <%= if key = Enum.at(@preview_keys, idx) do %>
                      <img
                        src={Library.presigned_url(key)}
                        alt=""
                        class="size-full object-cover rounded-[4px]"
                        crossorigin="anonymous"
                      />
                    <% else %>
                      <div class="size-full bg-base-200 rounded-[4px]" />
                    <% end %>
                  <% end %>
                </div>
              <% true -> %>
                <div class="size-full flex items-center justify-center text-neutral-content">
                  <.icon name="hero-squares-2x2" class="size-14" />
                </div>
            <% end %>
          </div>

          <div class="flex flex-col justify-between grow gap-4">
            <div class="space-y-2">
              <div class="flex flex-wrap items-start justify-between gap-3">
                <div>
                  <h1 class="text-3xl sm:text-4xl font-bold tracking-tight">{@collection.name}</h1>
                  <p :if={@collection.author} class="text-sm opacity-70 mt-1">
                    {@collection.author}
                  </p>
                </div>

                <div class="flex flex-wrap items-center gap-2">
                  <%= if @collection.book_count > 0 do %>
                    <button
                      :if={!@collection.is_completed}
                      id="hero-complete-collection-btn"
                      type="button"
                      phx-click="mark_collection_complete"
                      phx-value-id={@collection.id}
                      class="btn btn-sm btn-ghost gap-1.5"
                    >
                      <.icon name="hero-check-circle" class="size-4" /> Mark Played
                    </button>
                    <button
                      :if={@collection.is_completed}
                      id="hero-incomplete-collection-btn"
                      type="button"
                      phx-click="mark_collection_incomplete"
                      phx-value-id={@collection.id}
                      class="btn btn-sm btn-ghost text-secondary gap-1.5"
                    >
                      <.icon name="hero-check-circle-solid" class="size-4" /> Played
                    </button>
                  <% end %>

                  <%= if @can_manage_library do %>
                    <.link
                      id="edit-collection-btn"
                      navigate={
                        ~p"/library/collections/#{@collection.id}/edit?return_to=#{@self_path}"
                      }
                      class="btn btn-sm btn-outline gap-1.5"
                    >
                      <.icon name="hero-pencil" class="size-4" /> Edit
                    </.link>
                    <button
                      id="delete-collection-btn"
                      type="button"
                      phx-click="delete_collection"
                      phx-value-id={@collection.id}
                      data-confirm="Delete this collection? Books inside will remain in your library."
                      class="btn btn-sm btn-ghost text-error"
                      title="Delete Collection"
                      aria-label="Delete Collection"
                    >
                      <.icon name="hero-trash" class="size-4" />
                    </button>
                  <% end %>
                </div>
              </div>

              <p
                :if={@collection.description}
                class="text-sm opacity-80 max-w-2xl whitespace-pre-line"
              >
                {@collection.description}
              </p>
            </div>

            <div class="flex flex-wrap items-end justify-between gap-4 pt-2">
              <div :if={@collection.book_count > 0} class="w-full max-w-xs space-y-1">
                <div class="flex justify-between text-xs font-medium opacity-75">
                  <span>
                    {@collection.completed_count} of {@collection.book_count} completed
                  </span>
                  <span>{@completion_percent}%</span>
                </div>
                <progress
                  class="progress progress-primary w-full"
                  value={@collection.completed_count}
                  max={max(@collection.book_count, 1)}
                />
              </div>

              <.link
                :if={@next_book}
                id="play-next-btn"
                navigate={~p"/player/#{@next_book.id}"}
                class="btn btn-primary btn-sm gap-2"
              >
                <.icon name="hero-play" class="size-4" /> Play: {@next_book.title}
              </.link>
            </div>
          </div>
        </div>

        <div
          :if={@collection.collection_items == []}
          id="collection-empty-state"
          class="flex flex-col items-center justify-center py-16 text-center gap-3 bg-base-200/50 rounded-2xl"
        >
          <.icon name="hero-squares-2x2" class="size-12 opacity-40" />
          <p class="font-medium opacity-70">This collection is empty</p>
          <.link
            :if={@can_manage_library}
            navigate={~p"/library/collections/#{@collection.id}/edit?return_to=#{@self_path}"}
            class="btn btn-primary btn-sm mt-1 gap-1.5"
          >
            <.icon name="hero-pencil" class="size-4" /> Edit Collection
          </.link>
        </div>

        <div
          :if={@collection.collection_items != []}
          id="collection-items-list"
          class="grid grid-cols-2 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5 xl:grid-cols-6 gap-x-4 gap-y-6 sm:gap-x-6 sm:gap-y-8"
        >
          <div :for={item <- @collection.collection_items} id={"collection-item-#{item.id}"}>
            <%= if item.child_collection do %>
              <.collection_card
                id={"collection-child-#{item.child_collection.id}"}
                collection={item.child_collection}
                can_manage={@can_manage_library}
                sequence={item.sequence}
                edit_path={
                  ~p"/library/collections/#{item.child_collection.id}/edit?return_to=#{@self_path}"
                }
                navigate_to={
                  ~p"/library/collections/#{item.child_collection.id}?path=#{@child_path_param}"
                }
              />
            <% else %>
              <.book_card
                id={"collection-book-#{item.book.id}"}
                book={item.book}
                can_manage={@can_manage_library}
                sequence={item.sequence}
                edit_path={~p"/library/books/#{item.book.id}/edit?return_to=#{@self_path}"}
              />
            <% end %>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def handle_event("delete_collection", %{"id" => id_str}, socket) do
    with {:ok, target_id} <- parse_id(id_str),
         {:ok, nil} <- Library.delete_collection(target_id) do
      if target_id == socket.assigns.collection.id do
        {:noreply,
         socket
         |> put_flash(:info, "Collection deleted")
         |> push_navigate(to: ~p"/library")}
      else
        {:noreply,
         socket
         |> put_flash(:info, "Collection deleted")
         |> reload_collection()}
      end
    else
      _ -> {:noreply, put_flash(socket, :error, "Could not delete collection")}
    end
  end

  @impl true
  def handle_event("mark_collection_complete", %{"id" => id_str}, socket) do
    user_id = socket.assigns.current_scope.user.id

    with {:ok, target_id} <- parse_id(id_str) do
      :ok = Library.mark_collection_complete(user_id, target_id)
      {:noreply, reload_collection(socket)}
    else
      _ -> {:noreply, put_flash(socket, :error, "Could not mark collection complete")}
    end
  end

  @impl true
  def handle_event("mark_collection_incomplete", %{"id" => id_str}, socket) do
    user_id = socket.assigns.current_scope.user.id

    with {:ok, target_id} <- parse_id(id_str) do
      :ok = Library.mark_collection_incomplete(user_id, target_id)
      {:noreply, reload_collection(socket)}
    else
      _ -> {:noreply, put_flash(socket, :error, "Could not mark collection incomplete")}
    end
  end

  @impl true
  def handle_event("mark_complete", %{"id" => id}, socket) do
    user_id = socket.assigns.current_scope.user.id

    with {:ok, book_id} <- parse_id(id),
         book when not is_nil(book) <- Library.get_book(book_id),
         {:ok, chapter_id} <- progress_or_first_chapter_id(user_id, book),
         {:ok, _progress} <- Library.mark_book_complete(user_id, book_id, chapter_id) do
      {:noreply, reload_collection(socket)}
    else
      _ -> {:noreply, put_flash(socket, :error, "Could not mark book complete")}
    end
  end

  @impl true
  def handle_event("mark_incomplete", %{"id" => id}, socket) do
    user_id = socket.assigns.current_scope.user.id

    with {:ok, book_id} <- parse_id(id),
         {:ok, _progress} <- Library.mark_book_incomplete(user_id, book_id) do
      {:noreply, reload_collection(socket)}
    else
      _ -> {:noreply, put_flash(socket, :error, "Could not mark book incomplete")}
    end
  end

  @impl true
  def handle_event("delete_book", %{"id" => id}, socket) do
    with {:ok, book_id} <- parse_id(id),
         {:ok, _book} <- Library.delete_book(book_id) do
      {:noreply,
       socket
       |> put_flash(:info, "Book deleted successfully")
       |> reload_collection()}
    else
      _ -> {:noreply, put_flash(socket, :error, "Failed to delete book")}
    end
  end

  defp authorize_event(event, _params, socket) when event in @management_events do
    if Scope.can_manage_library?(socket.assigns.current_scope) do
      {:cont, socket}
    else
      {:halt, put_flash(socket, :error, "You do not have permission to modify collections")}
    end
  end

  defp authorize_event(_event, _params, socket), do: {:cont, socket}

  @impl true
  def handle_info(:books_updated, socket) do
    {:noreply, reload_collection(socket)}
  end

  defp reload_collection(socket) do
    user_id = socket.assigns.current_scope.user.id

    case Library.get_collection(socket.assigns.collection.id, user_id) do
      nil ->
        push_navigate(socket, to: ~p"/library")

      collection ->
        breadcrumbs = Library.collection_breadcrumbs(collection.id, socket.assigns.trail_ids)

        socket
        |> assign(:collection, collection)
        |> assign(:breadcrumbs, breadcrumbs)
        |> assign(:page_title, collection.name)
    end
  end

  defp find_next_book(%Collection{collection_items: items}) when is_list(items) do
    direct_books =
      items
      |> Enum.map(& &1.book)
      |> Enum.reject(&is_nil/1)

    Enum.find(direct_books, &(not &1.is_completed)) || List.first(direct_books)
  end

  defp find_next_book(_), do: nil

  defp breadcrumb_path(crumb_id, breadcrumbs, idx) do
    prefix = breadcrumbs |> Enum.take(idx) |> Enum.map(& &1.id)
    collection_path(crumb_id, prefix)
  end

  defp collection_path(collection_id, []), do: ~p"/library/collections/#{collection_id}"

  defp collection_path(collection_id, trail_ids) do
    ~p"/library/collections/#{collection_id}?path=#{Enum.join(trail_ids, ",")}"
  end

  defp parse_trail(nil), do: []

  defp parse_trail(path_str) when is_binary(path_str) do
    path_str
    |> String.split(",", trim: true)
    |> Enum.flat_map(fn part ->
      case parse_id(part) do
        {:ok, id} -> [id]
        _ -> []
      end
    end)
  end

  defp parse_trail(_), do: []

  defp progress_or_first_chapter_id(user_id, book) do
    case Library.get_listen_progress(user_id, book.id) do
      nil ->
        case List.first(book.chapters) do
          nil -> {:error, :no_chapters}
          chapter -> {:ok, chapter.id}
        end

      progress ->
        {:ok, progress.chapter_id}
    end
  end

  defp completion_percent(%{book_count: 0}), do: 0

  defp completion_percent(%{book_count: total, completed_count: done}) do
    round(done / total * 100)
  end

  defp parse_id(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer > 0 -> {:ok, integer}
      _ -> :error
    end
  end

  defp parse_id(value) when is_integer(value) and value > 0, do: {:ok, value}
  defp parse_id(_), do: :error
end

defmodule SonnetWeb.CollectionLive.Form do
  use SonnetWeb, :live_view

  alias Sonnet.Library
  alias Sonnet.Library.Collection

  @impl true
  def mount(params, _session, socket) do
    return_to = safe_return_to(params["return_to"])

    socket =
      socket
      |> allow_upload(:cover,
        accept: ~w(.jpg .jpeg .png .webp .gif .bmp),
        max_entries: 1,
        max_file_size: 10_000_000,
        auto_upload: true
      )
      |> assign(:return_to, return_to)
      |> assign(:add_search, "")
      |> assign(:add_search_form, to_form(%{"term" => ""}))
      |> assign(:available_collections, [])
      |> assign(:available_books, [])

    case apply_action(socket, socket.assigns.live_action, params) do
      {:ok, socket} ->
        {:ok, socket}

      {:error, :not_found} ->
        {:ok,
         socket
         |> put_flash(:error, "Collection not found")
         |> push_navigate(to: return_to)}
    end
  end

  defp apply_action(socket, :new, _params) do
    collection = %Collection{}

    {:ok,
     socket
     |> assign(:page_title, "New Collection")
     |> assign(:collection, collection)
     |> assign(:form, to_form(Collection.changeset(collection, %{})))}
  end

  defp apply_action(socket, :edit, %{"id" => id}) do
    user_id = socket.assigns.current_scope.user.id

    with {:ok, collection_id} <- parse_id(id),
         %Collection{} = collection <- Library.get_collection(collection_id, user_id) do
      {:ok,
       socket
       |> assign(:page_title, "Edit #{collection.name}")
       |> assign(:collection, collection)
       |> assign(:form, to_form(Collection.changeset(collection, %{})))
       |> assign(:available_collections, available_collections_for(collection, user_id))
       |> assign(:available_books, available_books_for(collection))}
    else
      _ -> {:error, :not_found}
    end
  end

  @impl true
  def render(assigns) do
    custom_cover =
      if is_binary(assigns.collection.cover_s3_key) and assigns.collection.cover_s3_key != "" do
        assigns.collection.cover_s3_key
      end

    preview_keys = assigns.collection.preview_cover_s3_keys || []
    pending_cover = List.first(assigns.uploads.cover.entries)

    show_picker? = assigns.live_action == :edit && String.trim(assigns.add_search) != ""

    {filtered_cols, filtered_books} =
      if show_picker? do
        filter_available(
          assigns.available_collections,
          assigns.available_books,
          assigns.add_search
        )
      else
        {[], []}
      end

    assigns =
      assigns
      |> assign(:custom_cover, custom_cover)
      |> assign(:preview_keys, preview_keys)
      |> assign(:pending_cover, pending_cover)
      |> assign(:show_picker?, show_picker?)
      |> assign(:filtered_add_collections, filtered_cols)
      |> assign(:filtered_add_books, filtered_books)

    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-3xl flex flex-col gap-6 pb-16 px-2">
        <div class="flex items-center gap-4 pt-6">
          <.link
            id="back-from-collection-form-link"
            navigate={@return_to}
            class="btn btn-ghost btn-circle"
            title="Back"
            aria-label="Back"
          >
            <.icon name="hero-arrow-left" class="size-5" />
          </.link>

          <div class="min-w-0 flex-1">
            <h1 class="text-2xl sm:text-3xl font-bold tracking-tight truncate">
              {if @live_action == :new, do: "New Collection", else: "Edit Collection"}
            </h1>
            <p :if={@live_action == :edit} class="text-sm opacity-65 truncate">
              {@collection.name}
            </p>
          </div>
        </div>

        <div class="card bg-base-200/60 border border-base-content/10">
          <div class="card-body">
            <.form
              for={@form}
              id="collection-form"
              phx-change="validate"
              phx-submit="save"
            >
              <div class="flex flex-col sm:flex-row gap-6 items-start">
                <div class="shrink-0 mx-auto sm:mx-0" phx-drop-target={@uploads.cover.ref}>
                  <label
                    for={@uploads.cover.ref}
                    id="collection-cover-dropzone"
                    class="block w-36 h-36 sm:w-40 sm:h-40 rounded-xl overflow-hidden bg-neutral relative cursor-pointer group border border-base-content/15 hover:border-primary/70 transition shadow-md focus-within:ring-2 focus-within:ring-primary"
                  >
                    <%= cond do %>
                      <% @pending_cover -> %>
                        <.live_img_preview entry={@pending_cover} class="size-full object-cover" />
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
                          <.icon name="hero-squares-2x2" class="size-12 opacity-60" />
                        </div>
                    <% end %>

                    <div class="absolute inset-x-0 bottom-0 bg-gradient-to-t from-black/80 via-black/45 to-transparent px-2.5 py-2 flex items-center justify-center gap-1.5 text-white text-xs font-medium opacity-85 group-hover:opacity-100 transition-opacity">
                      <.icon name="hero-photo" class="size-3.5 shrink-0" />
                      <span>{if @custom_cover, do: "Replace cover", else: "Custom cover"}</span>
                    </div>

                    <div
                      :if={
                        @pending_cover && @pending_cover.progress > 0 && @pending_cover.progress < 100
                      }
                      class="absolute inset-x-0 top-0 h-1 bg-black/40"
                    >
                      <div
                        class="h-full bg-primary transition-all"
                        style={"width: #{@pending_cover.progress}%"}
                      />
                    </div>

                    <.live_file_input upload={@uploads.cover} class="sr-only" />
                  </label>
                  <p class="text-[11px] opacity-55 text-center mt-1.5">Click or drop image</p>
                  <div :if={@live_action == :edit && @custom_cover} class="text-center mt-1">
                    <button
                      id="remove-collection-cover-btn"
                      type="button"
                      phx-click="remove_cover"
                      class="btn btn-xs btn-ghost text-error"
                    >
                      Remove custom cover
                    </button>
                  </div>
                </div>

                <div class="flex-1 w-full">
                  <.input
                    field={@form[:name]}
                    type="text"
                    label="Name"
                    placeholder="e.g. The Cosmere, Favorites"
                    required
                  />
                  <.input field={@form[:description]} type="textarea" label="Description" rows="3" />
                </div>
              </div>

              <div class="flex items-center justify-end gap-2 pt-4">
                <.link navigate={@return_to} class="btn btn-ghost">Cancel</.link>
                <.button
                  type="submit"
                  variant="primary"
                  phx-disable-with={if @live_action == :new, do: "Creating...", else: "Saving..."}
                >
                  {if @live_action == :new, do: "Create Collection", else: "Save Changes"}
                </.button>
              </div>
            </.form>
          </div>
        </div>

        <%!-- Contents management (add, nest, reorder, sequence, remove) --%>
        <div
          :if={@live_action == :edit}
          id="collection-contents-section"
          class="card bg-base-200/60 border border-base-content/10"
        >
          <div class="card-body space-y-5">
            <h2 class="text-lg font-bold">Contents</h2>

            <.form
              for={@add_search_form}
              id="add-items-search-form"
              phx-change="filter_add_items"
              phx-submit="filter_add_items"
            >
              <label class="input w-full bg-base-100">
                <.icon name="hero-magnifying-glass" class="size-4 opacity-50 shrink-0" />
                <input
                  id="add-items-search-input"
                  type="search"
                  name="term"
                  value={@add_search}
                  placeholder="Search books & collections to add, or type a new collection name..."
                  phx-debounce="150"
                  class="grow"
                />
              </label>
            </.form>

            <div
              :if={@show_picker?}
              id="collection-add-picker"
              class="rounded-xl bg-base-100/80 border border-base-content/10 p-2 space-y-3"
            >
              <button
                :if={String.trim(@add_search) != ""}
                id="quick-create-child-collection-btn"
                type="button"
                phx-click="quick_create_child_collection"
                class="w-full flex items-center gap-2.5 p-2 rounded-lg border border-dashed border-primary/40 bg-primary/5 hover:bg-primary/10 transition text-left"
              >
                <.icon name="hero-plus-circle" class="size-5 text-primary shrink-0" />
                <span class="text-sm font-medium truncate">
                  Create new collection "{String.trim(@add_search)}"
                </span>
              </button>

              <div class="max-h-60 overflow-y-auto space-y-3 pr-1">
                <div :if={@filtered_add_collections != []}>
                  <p class="text-[11px] font-bold uppercase tracking-wider opacity-50 px-2 mb-1">
                    Collections
                  </p>
                  <div class="space-y-0.5">
                    <button
                      :for={col <- @filtered_add_collections}
                      id={"add-option-collection-#{col.id}"}
                      type="button"
                      phx-click="add_existing_item"
                      phx-value-kind="collection"
                      phx-value-id={col.id}
                      class="w-full flex items-center gap-3 p-2 rounded-lg hover:bg-base-200 transition text-left"
                    >
                      <div class="w-8 h-8 rounded-md overflow-hidden bg-neutral shrink-0 flex items-center justify-center">
                        <%= if key = Collection.effective_cover_s3_key(col) do %>
                          <img
                            src={Library.presigned_url(key)}
                            alt=""
                            class="size-full object-cover"
                            crossorigin="anonymous"
                          />
                        <% else %>
                          <.icon name="hero-squares-2x2" class="size-4 text-neutral-content" />
                        <% end %>
                      </div>
                      <div class="min-w-0 flex-1">
                        <p class="text-sm font-medium truncate">{col.name}</p>
                        <p class="text-xs opacity-60 truncate">
                          {book_count_label(col.book_count)}
                        </p>
                      </div>
                      <.icon name="hero-plus" class="size-4 opacity-60 shrink-0" />
                    </button>
                  </div>
                </div>

                <div :if={@filtered_add_books != []}>
                  <p class="text-[11px] font-bold uppercase tracking-wider opacity-50 px-2 mb-1">
                    Books
                  </p>
                  <div class="space-y-0.5">
                    <button
                      :for={book <- @filtered_add_books}
                      id={"add-option-book-#{book.id}"}
                      type="button"
                      phx-click="add_existing_item"
                      phx-value-kind="book"
                      phx-value-id={book.id}
                      class="w-full flex items-center gap-3 p-2 rounded-lg hover:bg-base-200 transition text-left"
                    >
                      <div class="w-8 h-8 rounded-md overflow-hidden bg-neutral shrink-0 flex items-center justify-center">
                        <%= if book.cover_s3_key do %>
                          <img
                            src={Library.presigned_url(book.cover_s3_key)}
                            alt=""
                            class="size-full object-cover"
                            crossorigin="anonymous"
                          />
                        <% else %>
                          <.icon name="hero-book-open" class="size-4 text-neutral-content" />
                        <% end %>
                      </div>
                      <div class="min-w-0 flex-1">
                        <p class="text-sm font-medium truncate">{book.title}</p>
                        <p :if={book.author} class="text-xs opacity-60 truncate">{book.author}</p>
                      </div>
                      <.icon name="hero-plus" class="size-4 opacity-60 shrink-0" />
                    </button>
                  </div>
                </div>

                <p
                  :if={@filtered_add_collections == [] && @filtered_add_books == []}
                  class="text-sm opacity-60 text-center py-4"
                >
                  No matching books or collections available.
                </p>
              </div>
            </div>

            <p
              :if={@collection.collection_items == []}
              id="collection-edit-empty"
              class="text-sm opacity-60 text-center py-4"
            >
              No items yet.
            </p>

            <ul
              :if={@collection.collection_items != []}
              id="collection-order-list"
              phx-hook="SortableList"
              class="space-y-2"
            >
              <li
                :for={item <- @collection.collection_items}
                id={"order-item-#{item.id}"}
                data-sortable-id={item.id}
                class="flex items-center gap-3 p-2.5 rounded-xl bg-base-100 border border-base-content/10 cursor-grab active:cursor-grabbing"
              >
                <span class="opacity-45 shrink-0 px-1" aria-hidden="true">
                  <.icon name="hero-bars-2" class="size-5" />
                </span>

                <form phx-submit="update_sequence" class="shrink-0">
                  <input type="hidden" name="item_id" value={item.id} />
                  <input
                    id={"item-sequence-#{item.id}"}
                    type="text"
                    name="value"
                    value={item.sequence || ""}
                    placeholder="#"
                    phx-blur="update_sequence"
                    phx-value-item-id={item.id}
                    aria-label="Sequence number"
                    class="input input-sm input-bordered w-16 text-center font-mono"
                  />
                </form>

                <.order_item_thumb item={item} />

                <div class="min-w-0 flex-1">
                  <%= if item.child_collection do %>
                    <p class="font-semibold text-sm truncate">{item.child_collection.name}</p>
                    <p class="text-xs opacity-60 truncate">
                      {book_count_label(item.child_collection.book_count)}
                    </p>
                  <% else %>
                    <p class="font-semibold text-sm truncate">{item.book.title}</p>
                    <p :if={item.book.author} class="text-xs opacity-60 truncate">
                      {item.book.author}
                    </p>
                  <% end %>
                </div>

                <button
                  id={"remove-item-#{item.id}"}
                  type="button"
                  phx-click="remove_item"
                  phx-value-id={item.id}
                  class="btn btn-sm btn-ghost btn-circle text-error/80 hover:text-error"
                  title="Remove from collection"
                  aria-label="Remove from collection"
                >
                  <.icon name="hero-x-mark" class="size-4" />
                </button>
              </li>
            </ul>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp order_item_thumb(assigns) do
    ~H"""
    <div class="w-10 h-10 rounded-lg overflow-hidden bg-neutral shrink-0 flex items-center justify-center">
      <%= cond do %>
        <% @item.child_collection -> %>
          <% col = @item.child_collection %>
          <% keys = col.preview_cover_s3_keys || [] %>
          <%= cond do %>
            <% is_binary(col.cover_s3_key) && col.cover_s3_key != "" -> %>
              <img
                src={Library.presigned_url(col.cover_s3_key)}
                alt=""
                class="size-full object-cover"
                crossorigin="anonymous"
              />
            <% keys != [] -> %>
              <div class="grid grid-cols-2 grid-rows-2 gap-px size-full bg-base-300">
                <%= for idx <- 0..3 do %>
                  <%= if key = Enum.at(keys, idx) do %>
                    <img
                      src={Library.presigned_url(key)}
                      alt=""
                      class="size-full object-cover"
                      crossorigin="anonymous"
                    />
                  <% else %>
                    <div class="size-full bg-base-200" />
                  <% end %>
                <% end %>
              </div>
            <% true -> %>
              <.icon name="hero-squares-2x2" class="size-4 text-neutral-content" />
          <% end %>
        <% @item.book && @item.book.cover_s3_key -> %>
          <img
            src={Library.presigned_url(@item.book.cover_s3_key)}
            alt=""
            class="size-full object-cover"
            crossorigin="anonymous"
          />
        <% true -> %>
          <.icon name="hero-book-open" class="size-4 text-neutral-content" />
      <% end %>
    </div>
    """
  end

  @impl true
  def handle_event("remove_cover", _params, socket) do
    case Library.update_collection(socket.assigns.collection.id, %{"cover_s3_key" => nil}) do
      {:ok, _updated} ->
        {:noreply,
         socket
         |> put_flash(:info, "Custom cover removed")
         |> reload_collection()}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Could not remove cover")}
    end
  end

  @impl true
  def handle_event("validate", %{"collection" => params}, socket) do
    changeset =
      socket.assigns.collection
      |> Collection.changeset(params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :form, to_form(changeset))}
  end

  @impl true
  def handle_event("save", %{"collection" => params}, socket) do
    cover_s3_key =
      consume_uploaded_entries(socket, :cover, fn %{path: path}, entry ->
        {:ok, Sonnet.Media.process_cover_upload(path, entry.client_name)}
      end)
      |> case do
        [key] -> key
        [] -> nil
      end

    params =
      if cover_s3_key, do: Map.put(params, "cover_s3_key", cover_s3_key), else: params

    save_collection(socket, socket.assigns.live_action, params)
  end

  @impl true
  def handle_event("filter_add_items", %{"term" => term}, socket) do
    {:noreply,
     socket
     |> assign(:add_search, term)
     |> assign(:add_search_form, to_form(%{"term" => term}))}
  end

  @impl true
  def handle_event("add_existing_item", %{"kind" => kind, "id" => id_str}, socket) do
    collection_id = socket.assigns.collection.id

    result =
      with {:ok, target_id} <- parse_id(id_str) do
        case kind do
          "collection" -> Library.add_collection_to_collection(collection_id, target_id)
          "book" -> Library.add_book_to_collection(collection_id, target_id)
          _ -> {:error, :invalid_kind}
        end
      end

    case result do
      {:ok, _item} ->
        {:noreply, reload_collection(socket)}

      _ ->
        {:noreply, put_flash(socket, :error, "Could not add item")}
    end
  end

  @impl true
  def handle_event("quick_create_child_collection", _params, socket) do
    name = String.trim(socket.assigns.add_search)

    if name == "" do
      {:noreply, socket}
    else
      with {:ok, child} <- Library.create_collection(%{name: name}),
           {:ok, _item} <-
             Library.add_collection_to_collection(socket.assigns.collection.id, child.id) do
        {:noreply,
         socket
         |> assign(:add_search, "")
         |> assign(:add_search_form, to_form(%{"term" => ""}))
         |> reload_collection()}
      else
        {:error, %Ecto.Changeset{}} ->
          {:noreply, put_flash(socket, :error, "A collection with that name already exists")}

        _ ->
          {:noreply, put_flash(socket, :error, "Could not create collection")}
      end
    end
  end

  @impl true
  def handle_event("reorder_items", %{"ids" => ids}, socket) when is_list(ids) do
    parsed_ids =
      ids
      |> Enum.map(&parse_id/1)
      |> Enum.flat_map(fn
        {:ok, id} -> [id]
        _ -> []
      end)

    case Library.reorder_collection_items(socket.assigns.collection.id, parsed_ids) do
      :ok -> {:noreply, reload_collection(socket)}
      _ -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("update_sequence", %{"value" => value} = params, socket) do
    id_str = params["item_id"] || params["item-id"] || params["id"]

    with {:ok, item_id} <- parse_id(id_str),
         {:ok, _item} <- Library.update_collection_item(item_id, %{sequence: value}) do
      {:noreply, reload_collection(socket)}
    else
      _ -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("remove_item", %{"id" => id_str}, socket) do
    with {:ok, item_id} <- parse_id(id_str),
         {:ok, _deleted} <- Library.remove_collection_item(item_id) do
      {:noreply, reload_collection(socket)}
    else
      _ -> {:noreply, put_flash(socket, :error, "Could not remove item")}
    end
  end

  defp save_collection(socket, :new, params) do
    case Library.create_collection(params) do
      {:ok, collection} ->
        {:noreply,
         socket
         |> put_flash(:info, "Collection created")
         |> push_navigate(
           to:
             ~p"/library/collections/#{collection.id}/edit?return_to=/library/collections/#{collection.id}"
         )}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}
    end
  end

  defp save_collection(socket, :edit, params) do
    case Library.update_collection(socket.assigns.collection.id, params) do
      {:ok, _updated} ->
        {:noreply,
         socket
         |> put_flash(:info, "Collection updated")
         |> push_navigate(to: socket.assigns.return_to)}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}
    end
  end

  defp reload_collection(socket) do
    user_id = socket.assigns.current_scope.user.id

    case Library.get_collection(socket.assigns.collection.id, user_id) do
      nil ->
        push_navigate(socket, to: ~p"/library")

      collection ->
        socket
        |> assign(:collection, collection)
        |> assign(:available_collections, available_collections_for(collection, user_id))
        |> assign(:available_books, available_books_for(collection))
    end
  end

  defp available_collections_for(collection, user_id) do
    existing_child_ids =
      collection.collection_items
      |> Enum.map(& &1.child_collection_id)
      |> Enum.reject(&is_nil/1)
      |> MapSet.new()

    blocked_ids = MapSet.union(existing_child_ids, Library.ancestor_collection_ids(collection.id))

    Library.list_collections(user_id)
    |> Enum.reject(&MapSet.member?(blocked_ids, &1.id))
  end

  defp available_books_for(collection) do
    existing_book_ids =
      collection.collection_items
      |> Enum.map(& &1.book_id)
      |> Enum.reject(&is_nil/1)
      |> MapSet.new()

    Library.list_books()
    |> Enum.reject(&MapSet.member?(existing_book_ids, &1.id))
  end

  defp filter_available(collections, books, term) do
    trimmed = term |> to_string() |> String.trim() |> String.downcase()

    if trimmed == "" do
      {collections, books}
    else
      filtered_cols =
        Enum.filter(collections, fn c ->
          String.contains?(String.downcase(c.name || ""), trimmed) ||
            String.contains?(String.downcase(c.author || ""), trimmed)
        end)

      filtered_books =
        Enum.filter(books, fn b ->
          String.contains?(String.downcase(b.title || ""), trimmed) ||
            String.contains?(String.downcase(b.author || ""), trimmed)
        end)

      {filtered_cols, filtered_books}
    end
  end

  defp book_count_label(0), do: "Empty"
  defp book_count_label(1), do: "1 book"
  defp book_count_label(n), do: "#{n} books"

  defp safe_return_to(path) when is_binary(path) do
    if String.starts_with?(path, "/library") and not String.starts_with?(path, "//") do
      path
    else
      ~p"/library"
    end
  end

  defp safe_return_to(_), do: ~p"/library"

  defp parse_id(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer > 0 -> {:ok, integer}
      _ -> :error
    end
  end

  defp parse_id(value) when is_integer(value) and value > 0, do: {:ok, value}
  defp parse_id(_), do: :error
end

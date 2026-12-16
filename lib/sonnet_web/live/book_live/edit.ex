defmodule SonnetWeb.BookLive.Edit do
  use SonnetWeb, :live_view

  alias Sonnet.Library
  alias Sonnet.Library.Book

  @impl true
  def mount(%{"id" => id} = params, _session, socket) do
    return_to = safe_return_to(params["return_to"])

    with {:ok, book_id} <- parse_id(id),
         %Book{} = book <- Library.get_book(book_id) do
      socket =
        socket
        |> allow_upload(:cover,
          accept: ~w(.jpg .jpeg .png .webp .gif .bmp),
          max_entries: 1,
          max_file_size: 10_000_000,
          auto_upload: true
        )
        |> assign(:page_title, "Edit #{book.title}")
        |> assign(:book, book)
        |> assign(:return_to, return_to)
        |> assign(:form, to_form(Book.changeset(book, %{})))
        |> assign(:genres_text, Enum.join(book.genres || [], ", "))

      {:ok, socket}
    else
      _ ->
        {:ok,
         socket
         |> put_flash(:error, "Book not found")
         |> push_navigate(to: return_to)}
    end
  end

  @impl true
  def render(assigns) do
    pending_cover = List.first(assigns.uploads.cover.entries)
    assigns = assign(assigns, :pending_cover, pending_cover)

    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-3xl flex flex-col gap-6 pb-16 px-2">
        <div class="flex items-center gap-4 pt-6">
          <.link
            id="back-from-edit-book-link"
            navigate={@return_to}
            class="btn btn-ghost btn-circle"
            title="Back"
            aria-label="Back"
          >
            <.icon name="hero-arrow-left" class="size-5" />
          </.link>

          <div class="min-w-0 flex-1">
            <h1 class="text-2xl sm:text-3xl font-bold tracking-tight truncate">Edit Book</h1>
            <p class="text-sm opacity-65 truncate">{@book.title}</p>
          </div>

          <.link
            id="match-metadata-link"
            navigate={match_book_path(@book.id, @return_to)}
            class="btn btn-outline btn-sm gap-1.5 shrink-0"
          >
            <.icon name="hero-magnifying-glass" class="size-4" />
            <span>Match Metadata</span>
          </.link>
        </div>

        <div class="card bg-base-200/60 border border-base-content/10">
          <div class="card-body">
            <.form
              for={@form}
              id="edit-book-form"
              phx-change="validate"
              phx-submit="save"
            >
              <div class="flex flex-col sm:flex-row gap-6 items-start">
                <div class="shrink-0 mx-auto sm:mx-0 mb-2" phx-drop-target={@uploads.cover.ref}>
                  <label
                    for={@uploads.cover.ref}
                    id="book-cover-dropzone"
                    class="block w-36 h-36 sm:w-40 sm:h-40 rounded-xl overflow-hidden bg-neutral relative cursor-pointer group border border-base-content/15 hover:border-primary/70 transition shadow-md focus-within:ring-2 focus-within:ring-primary"
                  >
                    <%= cond do %>
                      <% @pending_cover -> %>
                        <.live_img_preview entry={@pending_cover} class="size-full object-cover" />
                      <% @book.cover_s3_key -> %>
                        <img
                          src={Library.presigned_url(@book.cover_s3_key)}
                          alt={@book.title}
                          class="size-full object-cover"
                          crossorigin="anonymous"
                        />
                      <% true -> %>
                        <div class="size-full flex items-center justify-center text-neutral-content">
                          <.icon name="hero-book-open" class="size-12 opacity-60" />
                        </div>
                    <% end %>

                    <div class="absolute inset-x-0 bottom-0 bg-gradient-to-t from-black/80 via-black/45 to-transparent px-2.5 py-2 flex items-center justify-center gap-1.5 text-white text-xs font-medium opacity-85 group-hover:opacity-100 transition-opacity">
                      <.icon name="hero-photo" class="size-3.5 shrink-0" />
                      <span>Replace cover</span>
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
                </div>

                <div class="flex-1 w-full">
                  <.input field={@form[:title]} type="text" label="Title" required />
                  <.input field={@form[:subtitle]} type="text" label="Subtitle" />
                </div>
              </div>

              <div class="grid grid-cols-1 sm:grid-cols-2 gap-x-4">
                <.input field={@form[:author]} type="text" label="Author" />
                <.input field={@form[:narrator]} type="text" label="Narrator" />

                <div class="sm:col-span-2">
                  <.input field={@form[:description]} type="textarea" label="Description" rows="4" />
                </div>

                <.input
                  field={@form[:published_year]}
                  type="number"
                  label="Published Year"
                  min="1"
                  max="9999"
                />
                <.input field={@form[:publisher]} type="text" label="Publisher" />

                <.input field={@form[:asin]} type="text" label="ASIN" placeholder="B08G9PRS1K" />
                <.input field={@form[:isbn]} type="text" label="ISBN" />

                <.input field={@form[:language]} type="text" label="Language" placeholder="English" />
                <div class="fieldset mb-2">
                  <label>
                    <span class="label mb-1">Genres (comma-separated)</span>
                    <input
                      id="edit-book-genres"
                      type="text"
                      name="book[genres]"
                      value={@genres_text}
                      placeholder="Fantasy, Epic Fantasy"
                      class="w-full input"
                    />
                  </label>
                </div>
              </div>

              <div class="flex items-center justify-end gap-2 pt-4">
                <.link navigate={@return_to} class="btn btn-ghost">Cancel</.link>
                <.button type="submit" variant="primary" phx-disable-with="Saving...">
                  Save Changes
                </.button>
              </div>
            </.form>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def handle_event("validate", %{"book" => book_params}, socket) do
    changeset =
      socket.assigns.book
      |> Book.changeset(book_params)
      |> Map.put(:action, :validate)

    genres_text = Map.get(book_params, "genres", socket.assigns.genres_text)

    {:noreply,
     socket
     |> assign(:form, to_form(changeset))
     |> assign(:genres_text, genres_text)}
  end

  @impl true
  def handle_event("save", %{"book" => book_params}, socket) do
    cover_s3_key =
      consume_uploaded_entries(socket, :cover, fn %{path: path}, entry ->
        {:ok, Sonnet.Media.process_cover_upload(path, entry.client_name)}
      end)
      |> case do
        [key] -> key
        [] -> nil
      end

    book_params =
      if cover_s3_key, do: Map.put(book_params, "cover_s3_key", cover_s3_key), else: book_params

    case Library.update_book(socket.assigns.book.id, book_params) do
      {:ok, _updated_book} ->
        {:noreply,
         socket
         |> put_flash(:info, "Book updated successfully")
         |> push_navigate(to: socket.assigns.return_to)}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Could not update book")}
    end
  end

  defp match_book_path(book_id, return_to) do
    edit_return =
      if return_to == ~p"/library" do
        ~p"/library/books/#{book_id}/edit"
      else
        ~p"/library/books/#{book_id}/edit?#{%{return_to: return_to}}"
      end

    ~p"/library/books/#{book_id}/match?#{%{return_to: edit_return}}"
  end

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

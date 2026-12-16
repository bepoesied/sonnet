defmodule SonnetWeb.MetadataLive do
  use SonnetWeb, :live_view

  alias Sonnet.Library
  alias Sonnet.Metadata

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Library.subscribe()

    socket =
      socket
      |> assign(:page_title, "Metadata")
      |> assign(:filter, :missing)
      |> assign(:search, "")
      |> assign(:search_form, to_form(%{"term" => ""}))
      |> reload_books()

    {:ok, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-4xl flex flex-col gap-6 pb-16 px-2">
        <div class="flex flex-wrap items-center justify-between gap-4 pt-6">
          <div class="flex items-center gap-4 min-w-0">
            <.link
              id="back-from-metadata-link"
              navigate={~p"/library"}
              class="btn btn-ghost btn-circle shrink-0"
              title="Back to Library"
              aria-label="Back to Library"
            >
              <.icon name="hero-arrow-left" class="size-5" />
            </.link>

            <div class="flex items-center gap-3 min-w-0">
              <h1 class="text-2xl sm:text-3xl font-bold tracking-tight truncate">Metadata</h1>
              <span
                :if={@missing_count > 0}
                id="metadata-missing-count"
                class="badge badge-warning badge-soft font-semibold"
              >
                {@missing_count} missing
              </span>
            </div>
          </div>

          <div class="flex flex-wrap items-center gap-3 w-full sm:w-auto">
            <div class="join">
              <button
                id="metadata-filter-missing"
                type="button"
                phx-click="filter"
                phx-value-filter="missing"
                class={[
                  "btn btn-sm join-item",
                  if(@filter == :missing, do: "btn-primary", else: "btn-ghost bg-base-200/60")
                ]}
              >
                Missing
              </button>
              <button
                id="metadata-filter-all"
                type="button"
                phx-click="filter"
                phx-value-filter="all"
                class={[
                  "btn btn-sm join-item",
                  if(@filter == :all, do: "btn-primary", else: "btn-ghost bg-base-200/60")
                ]}
              >
                All Books
              </button>
            </div>

            <.form
              for={@search_form}
              id="metadata-queue-search-form"
              phx-change="search"
              phx-submit="search"
              class="flex-1 sm:w-56"
            >
              <label class="input input-sm w-full">
                <.icon name="hero-magnifying-glass" class="size-4 opacity-50 shrink-0" />
                <input
                  id="metadata-queue-search-input"
                  type="search"
                  placeholder="Filter books..."
                  value={@search_form[:term].value}
                  phx-debounce="200"
                  name={@search_form[:term].name}
                  class="grow"
                />
              </label>
            </.form>
          </div>
        </div>

        <div
          :if={@books_empty?}
          id="metadata-queue-empty"
          class="flex flex-col items-center justify-center py-20 text-center gap-3 bg-base-200/50 rounded-2xl border border-base-content/10"
        >
          <.icon
            name={
              if @filter == :missing && @search == "", do: "hero-check-circle", else: "hero-book-open"
            }
            class="size-10 opacity-40"
          />
          <p class="font-medium opacity-75">
            {if @filter == :missing && @search == "",
              do: "All books have complete metadata",
              else: "No matching books"}
          </p>
        </div>

        <div
          id="metadata-queue-list"
          phx-update="stream"
          class={["flex flex-col gap-2.5", @books_empty? && "hidden"]}
        >
          <div
            :for={{dom_id, book} <- @streams.books}
            id={dom_id}
            class="card bg-base-200/60 border border-base-content/10"
          >
            <div class="card-body p-3.5 sm:p-4 flex-row items-center gap-4">
              <div class="w-14 h-14 rounded-lg overflow-hidden bg-neutral shrink-0">
                <img
                  :if={book.cover_s3_key}
                  src={Library.presigned_url(book.cover_s3_key)}
                  alt={book.title}
                  class="size-full object-cover"
                  crossorigin="anonymous"
                />
                <div
                  :if={!book.cover_s3_key}
                  class="size-full flex items-center justify-center text-neutral-content"
                >
                  <.icon name="hero-book-open" class="size-6 opacity-50" />
                </div>
              </div>

              <div class="min-w-0 flex-1 flex flex-col gap-1">
                <div class="flex flex-wrap items-baseline gap-x-2">
                  <span class="font-semibold truncate">{book.title}</span>
                  <span :if={book.author} class="text-sm opacity-65 truncate">{book.author}</span>
                </div>

                <div class="flex flex-wrap items-center gap-1.5">
                  <span :if={book.asin} class="badge badge-xs badge-outline font-mono opacity-70">
                    {book.asin}
                  </span>
                  <span
                    :for={field <- Metadata.missing_fields(book)}
                    class="badge badge-xs badge-warning badge-soft"
                  >
                    Missing {field}
                  </span>
                  <span
                    :if={Metadata.missing_fields(book) == []}
                    class="badge badge-xs badge-success badge-soft"
                  >
                    Complete
                  </span>
                </div>
              </div>

              <div class="flex items-center gap-1.5 shrink-0">
                <.link
                  id={"metadata-edit-#{book.id}"}
                  navigate={~p"/library/books/#{book.id}/edit?#{%{return_to: ~p"/library/metadata"}}"}
                  class="btn btn-ghost btn-sm"
                >
                  Edit
                </.link>
                <.link
                  id={"metadata-match-#{book.id}"}
                  navigate={
                    ~p"/library/books/#{book.id}/match?#{%{return_to: ~p"/library/metadata", queue: "1"}}"
                  }
                  class="btn btn-primary btn-sm gap-1.5"
                >
                  <.icon name="hero-magnifying-glass" class="size-3.5" />
                  <span>Match</span>
                </.link>
              </div>
            </div>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def handle_event("filter", %{"filter" => filter}, socket) do
    parsed_filter = if filter == "all", do: :all, else: :missing

    {:noreply,
     socket
     |> assign(:filter, parsed_filter)
     |> reload_books()}
  end

  @impl true
  def handle_event("search", %{"term" => term}, socket) do
    term = String.trim(term)

    {:noreply,
     socket
     |> assign(:search, term)
     |> assign(:search_form, to_form(%{"term" => term}))
     |> reload_books()}
  end

  @impl true
  def handle_info(:books_updated, socket) do
    {:noreply, reload_books(socket)}
  end

  defp reload_books(socket) do
    books =
      Metadata.list_books_for_metadata(
        filter: socket.assigns.filter,
        search: socket.assigns.search
      )

    socket
    |> assign(:missing_count, Metadata.count_books_needing_metadata())
    |> assign(:books_empty?, books == [])
    |> stream(:books, books, reset: true)
  end
end

defmodule SonnetWeb.BookLive.Match do
  use SonnetWeb, :live_view

  alias Sonnet.Library
  alias Sonnet.Library.Book
  alias Sonnet.Metadata
  alias Sonnet.Metadata.Result

  @impl true
  def mount(%{"id" => id} = params, _session, socket) do
    with {:ok, book_id} <- parse_id(id),
         %Book{} = book <- Library.get_book(book_id) do
      default_return = ~p"/library/books/#{book.id}/edit"
      return_to = safe_return_to(params["return_to"], default_return)

      title = book.title || ""
      author = book.author || ""

      initial_asin =
        if String.trim(title) == "" and String.trim(author) == "", do: book.asin || "", else: ""

      search_params = %{
        "title" => title,
        "author" => author,
        "asin" => initial_asin
      }

      socket =
        socket
        |> assign(:page_title, "Match Metadata · #{book.title}")
        |> assign(:book, book)
        |> assign(:return_to, return_to)
        |> assign(:api_configured?, Metadata.configured?())
        |> assign(:search_form, to_form(search_params, as: :search))
        |> assign(:searching?, false)
        |> assign(:searched?, false)
        |> assign(:search_error, nil)
        |> assign(:candidates, [])
        |> assign(:applying_id, nil)

      {:ok, socket}
    else
      _ ->
        {:ok,
         socket
         |> put_flash(:error, "Book not found")
         |> push_navigate(to: safe_return_to(params["return_to"], ~p"/library"))}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-4xl flex flex-col gap-6 pb-16 px-2">
        <div class="flex items-center justify-between gap-4 pt-6">
          <div class="flex items-center gap-4 min-w-0">
            <.link
              id="back-from-match-book-link"
              navigate={@return_to}
              class="btn btn-ghost btn-circle shrink-0"
              title="Back"
              aria-label="Back"
            >
              <.icon name="hero-arrow-left" class="size-5" />
            </.link>

            <.cover_thumb
              src={Library.presigned_url(@book.cover_s3_key)}
              alt={@book.title}
              class="w-12 h-12 border border-base-content/10"
            />

            <div class="min-w-0">
              <h1 class="text-2xl sm:text-3xl font-bold tracking-tight truncate">
                Match Metadata
              </h1>
              <div class="flex flex-wrap items-center gap-2 text-sm opacity-65">
                <span class="truncate">
                  {@book.title}{if @book.author, do: " · #{@book.author}", else: ""}
                </span>
                <span :if={@book.asin} class="badge badge-xs badge-outline font-mono">
                  {@book.asin}
                </span>
              </div>
            </div>
          </div>
        </div>

        <.metadata_api_key_alert configured={@api_configured?} />

        <div class="card bg-base-200/60 border border-base-content/10">
          <div class="card-body">
            <.form for={@search_form} id="metadata-search-form" phx-submit="search">
              <div class="grid grid-cols-1 sm:grid-cols-12 gap-x-4 items-end">
                <div class="sm:col-span-6">
                  <.input field={@search_form[:title]} type="text" label="Title" />
                </div>
                <div class="sm:col-span-6">
                  <.input field={@search_form[:author]} type="text" label="Author" />
                </div>
                <div class="sm:col-span-9">
                  <.input
                    field={@search_form[:asin]}
                    type="text"
                    label="ASIN"
                    placeholder="B08G9PRS1K (overrides title & author)"
                  />
                </div>
                <div class="sm:col-span-3 mb-2">
                  <.button
                    id="metadata-search-btn"
                    type="submit"
                    class="btn btn-primary w-full gap-1.5"
                    disabled={!@api_configured? || @searching? || not is_nil(@applying_id)}
                  >
                    <span :if={@searching?} class="loading loading-spinner loading-xs" />
                    <.icon :if={!@searching?} name="hero-magnifying-glass" class="size-4" />
                    <span>{if @searching?, do: "Searching...", else: "Search"}</span>
                  </.button>
                </div>
              </div>
            </.form>
          </div>
        </div>

        <div
          :if={@search_error}
          id="metadata-search-error"
          role="alert"
          class="alert alert-error alert-soft"
        >
          <.icon name="hero-exclamation-circle" class="size-5 shrink-0" />
          <span>{@search_error}</span>
        </div>

        <div
          :if={@searching?}
          id="metadata-search-loading"
          class="flex items-center justify-center py-12 gap-3 opacity-70"
        >
          <span class="loading loading-spinner loading-md" />
          <span class="text-sm font-medium">Searching AudiobookDB...</span>
        </div>

        <div
          :if={!@searching? && @searched? && @candidates == [] && is_nil(@search_error)}
          id="metadata-no-results"
          class="flex flex-col items-center justify-center py-12 text-center gap-2 bg-base-200/40 rounded-2xl border border-base-content/10"
        >
          <.icon name="hero-magnifying-glass" class="size-8 opacity-40" />
          <p class="font-medium opacity-75">No matches found</p>
        </div>

        <div
          :if={!@searching? && @candidates != []}
          id="metadata-candidates"
          class="flex flex-col gap-3"
        >
          <h2 class="text-xs font-bold uppercase tracking-wider opacity-60 px-1">
            Matches ({length(@candidates)})
          </h2>

          <button
            :for={candidate <- @candidates}
            id={"candidate-#{candidate.id}"}
            type="button"
            phx-click="apply_candidate"
            phx-value-id={candidate.id}
            disabled={not is_nil(@applying_id)}
            class={[
              "card bg-base-200/60 border transition text-left w-full",
              if(@applying_id == candidate.id,
                do: "border-primary bg-base-200",
                else: "border-base-content/10 hover:bg-base-200 hover:border-primary/50"
              ),
              if(not is_nil(@applying_id) && @applying_id != candidate.id,
                do: "opacity-50 cursor-not-allowed",
                else: "cursor-pointer"
              )
            ]}
          >
            <span class="card-body p-4 flex-row items-start gap-4 w-full">
              <.cover_thumb
                src={candidate.cover_url}
                alt={candidate.title || ""}
                class="w-20 h-20"
                icon_class="size-7 opacity-50"
                external
              />

              <span class="min-w-0 flex-1 flex flex-col gap-1">
                <span class="flex flex-wrap items-baseline gap-x-2 gap-y-0.5">
                  <span class="font-semibold text-base leading-snug">{candidate.title}</span>
                  <span :if={candidate.subtitle} class="text-sm opacity-65">
                    {candidate.subtitle}
                  </span>
                </span>

                <span class="text-sm opacity-80 flex flex-wrap gap-x-2">
                  <span :if={Result.author(candidate)}>{Result.author(candidate)}</span>
                  <span :if={Result.narrator(candidate)} class="opacity-70">
                    Narrated by {Result.narrator(candidate)}
                  </span>
                </span>

                <span :if={candidate.description} class="block text-xs opacity-60 line-clamp-2 mt-0.5">
                  {candidate.description}
                </span>

                <span class="flex flex-wrap items-center gap-1.5 pt-1">
                  <span :if={candidate.published_year} class="badge badge-sm badge-ghost">
                    {candidate.published_year}
                  </span>
                  <span :if={candidate.runtime_length_min} class="badge badge-sm badge-ghost">
                    {format_runtime(candidate.runtime_length_min)}
                  </span>
                  <span :if={candidate.publisher} class="badge badge-sm badge-ghost">
                    {candidate.publisher}
                  </span>
                  <span :if={candidate.disambiguation} class="badge badge-sm badge-ghost">
                    {candidate.disambiguation}
                  </span>
                  <span :if={candidate.series} class="badge badge-sm badge-primary badge-soft">
                    {format_series(candidate.series)}
                  </span>
                  <span :if={candidate.asin} class="badge badge-sm badge-outline opacity-70 font-mono">
                    {candidate.asin}
                  </span>
                </span>
              </span>

              <span class="self-center shrink-0">
                <%= if @applying_id == candidate.id do %>
                  <span class="loading loading-spinner loading-sm text-primary" />
                <% else %>
                  <.icon name="hero-check-circle" class="size-5 opacity-40" />
                <% end %>
              </span>
            </span>
          </button>
        </div>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def handle_event("search", _params, %{assigns: %{applying_id: id}} = socket)
      when not is_nil(id) do
    {:noreply, socket}
  end

  def handle_event("search", %{"search" => search_params}, socket) do
    if has_search_terms?(search_params) do
      {:noreply, run_search(socket, search_params)}
    else
      {:noreply,
       socket
       |> assign(:search_form, to_form(search_params, as: :search))
       |> assign(:search_error, "Enter a title, author, or ASIN")}
    end
  end

  @impl true
  def handle_event("apply_candidate", %{"id" => candidate_id}, socket) do
    case Enum.find(socket.assigns.candidates, &(&1.id == candidate_id)) do
      %Result{} = result when is_nil(socket.assigns.applying_id) ->
        book = socket.assigns.book

        socket =
          socket
          |> assign(:applying_id, candidate_id)
          |> start_async(:apply_metadata, fn -> Metadata.apply_to_book(book, result) end)

        {:noreply, socket}

      _ ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_async(:metadata_search, {:ok, {:ok, results}}, socket) do
    {:noreply,
     socket
     |> assign(:searching?, false)
     |> assign(:candidates, results)}
  end

  @impl true
  def handle_async(:metadata_search, {:ok, {:error, reason}}, socket) do
    {:noreply,
     socket
     |> assign(:searching?, false)
     |> assign(:search_error, Metadata.error_message(reason))}
  end

  @impl true
  def handle_async(:metadata_search, {:exit, _reason}, socket) do
    {:noreply,
     socket
     |> assign(:searching?, false)
     |> assign(:search_error, Metadata.error_message(:unknown))}
  end

  @impl true
  def handle_async(:apply_metadata, {:ok, {:ok, _updated_book}}, socket) do
    {:noreply,
     socket
     |> assign(:applying_id, nil)
     |> put_flash(:info, "Metadata updated")
     |> push_navigate(to: socket.assigns.return_to)}
  end

  @impl true
  def handle_async(:apply_metadata, {:ok, {:error, reason}}, socket) do
    {:noreply,
     socket
     |> assign(:applying_id, nil)
     |> put_flash(:error, Metadata.error_message(reason, "Could not update book metadata"))}
  end

  @impl true
  def handle_async(:apply_metadata, {:exit, _reason}, socket) do
    {:noreply,
     socket
     |> assign(:applying_id, nil)
     |> put_flash(:error, "Could not update book metadata")}
  end

  defp run_search(socket, search_params) do
    query = %{
      asin: Map.get(search_params, "asin", ""),
      title: Map.get(search_params, "title", ""),
      author: Map.get(search_params, "author", "")
    }

    socket
    |> assign(:search_form, to_form(search_params, as: :search))
    |> assign(:searching?, true)
    |> assign(:searched?, true)
    |> assign(:search_error, nil)
    |> assign(:candidates, [])
    |> start_async(:metadata_search, fn -> Metadata.search(query) end)
  end

  defp has_search_terms?(params) do
    Enum.any?(~w(asin title author), fn key ->
      params |> Map.get(key, "") |> to_string() |> String.trim() != ""
    end)
  end

  defp format_series(%{name: name, position: pos}) when is_binary(pos) and pos != "" do
    "#{name} (##{pos})"
  end

  defp format_series(%{name: name}), do: name

  defp format_runtime(minutes) when is_integer(minutes) and minutes > 0 do
    hours = div(minutes, 60)
    rem_min = rem(minutes, 60)

    cond do
      hours > 0 and rem_min > 0 -> "#{hours}h #{rem_min}m"
      hours > 0 -> "#{hours}h"
      true -> "#{rem_min}m"
    end
  end

  defp format_runtime(_), do: nil
end

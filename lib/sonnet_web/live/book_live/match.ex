defmodule SonnetWeb.BookLive.Match do
  use SonnetWeb, :live_view

  alias Sonnet.Library
  alias Sonnet.Library.Book
  alias Sonnet.Metadata
  alias Sonnet.Metadata.Result
  alias Sonnet.Repo

  @impl true
  def mount(%{"id" => id} = params, _session, socket) do
    queue_mode? = params["queue"] == "1"

    with {:ok, book_id} <- parse_id(id),
         %Book{} = book <- Library.get_book(book_id) do
      book = Repo.preload(book, :collections)
      default_return = ~p"/library/books/#{book.id}/edit"
      return_to = safe_return_to(params["return_to"], default_return)
      next_book = if queue_mode?, do: Metadata.next_book_needing_metadata(book.id), else: nil

      search_params = %{
        "title" => book.title || "",
        "author" => book.author || "",
        "asin" => book.asin || "",
        "region" => "us"
      }

      socket =
        socket
        |> assign(:page_title, "Match Metadata · #{book.title}")
        |> assign(:book, book)
        |> assign(:return_to, return_to)
        |> assign(:queue_mode?, queue_mode?)
        |> assign(:next_book, next_book)
        |> assign(:regions, Metadata.regions())
        |> assign(:search_form, to_form(search_params, as: :search))
        |> assign(:apply_form, to_form(%{}, as: :apply))
        |> assign(:searching?, false)
        |> assign(:searched?, false)
        |> assign(:search_error, nil)
        |> assign(:candidates, [])
        |> assign(:selected_result, nil)
        |> assign(:diff_rows, [])
        |> assign(:selected_fields, MapSet.new())
        |> assign(:applying?, false)
        |> assign(:apply_after, :return)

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

            <div class="min-w-0">
              <h1 class="text-2xl sm:text-3xl font-bold tracking-tight truncate">
                Match Metadata
              </h1>
              <p class="text-sm opacity-65 truncate">
                {@book.title}{if @book.author, do: " · #{@book.author}", else: ""}
              </p>
            </div>
          </div>

          <div :if={@queue_mode? && @next_book} class="shrink-0">
            <.link
              id="skip-queue-book-link"
              navigate={queue_match_path(@next_book.id, @return_to)}
              class="btn btn-ghost btn-sm gap-1"
            >
              <span>Skip</span>
              <.icon name="hero-arrow-right" class="size-4" />
            </.link>
          </div>
        </div>

        <div class="card bg-base-200/60 border border-base-content/10">
          <div class="card-body">
            <.form
              for={@search_form}
              id="metadata-search-form"
              phx-submit="search"
              phx-change="validate_search"
            >
              <div class="grid grid-cols-1 sm:grid-cols-12 gap-x-4 items-end">
                <div class="sm:col-span-5">
                  <.input field={@search_form[:title]} type="text" label="Title" />
                </div>
                <div class="sm:col-span-4">
                  <.input field={@search_form[:author]} type="text" label="Author" />
                </div>
                <div class="sm:col-span-3">
                  <.input
                    field={@search_form[:region]}
                    type="select"
                    label="Region"
                    options={@regions}
                  />
                </div>
                <div class="sm:col-span-9">
                  <.input
                    field={@search_form[:asin]}
                    type="text"
                    label="ASIN"
                    placeholder="B08G9PRS1K"
                  />
                </div>
                <div class="sm:col-span-3 mb-2">
                  <.button
                    id="metadata-search-btn"
                    type="submit"
                    variant="primary"
                    class="btn btn-primary w-full gap-1.5"
                    disabled={@searching?}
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
          <span class="text-sm font-medium">Searching catalog...</span>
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
          :if={!@searching? && @candidates != [] && is_nil(@selected_result)}
          id="metadata-candidates"
          class="flex flex-col gap-3"
        >
          <h2 class="text-xs font-bold uppercase tracking-wider opacity-60 px-1">
            Matches ({length(@candidates)})
          </h2>

          <button
            :for={candidate <- @candidates}
            id={"candidate-#{candidate.asin}"}
            type="button"
            phx-click="select_candidate"
            phx-value-asin={candidate.asin}
            class="card bg-base-200/60 hover:bg-base-200 border border-base-content/10 hover:border-primary/50 transition text-left cursor-pointer"
          >
            <div class="card-body p-4 flex-row items-start gap-4">
              <div class="w-16 h-16 sm:w-20 sm:h-20 rounded-lg overflow-hidden bg-neutral shrink-0">
                <img
                  :if={candidate.cover_url}
                  src={candidate.cover_url}
                  alt={candidate.title}
                  class="size-full object-cover"
                />
                <div
                  :if={!candidate.cover_url}
                  class="size-full flex items-center justify-center text-neutral-content"
                >
                  <.icon name="hero-book-open" class="size-7 opacity-50" />
                </div>
              </div>

              <div class="min-w-0 flex-1 flex flex-col gap-1">
                <div class="flex flex-wrap items-baseline gap-x-2 gap-y-0.5">
                  <span class="font-semibold text-base leading-snug">{candidate.title}</span>
                  <span :if={candidate.subtitle} class="text-sm opacity-65">
                    {candidate.subtitle}
                  </span>
                </div>

                <div class="text-sm opacity-80 flex flex-wrap gap-x-2">
                  <span :if={Result.author(candidate)}>{Result.author(candidate)}</span>
                  <span :if={Result.narrator(candidate)} class="opacity-70">
                    Narrated by {Result.narrator(candidate)}
                  </span>
                </div>

                <div class="flex flex-wrap items-center gap-1.5 pt-1">
                  <span :if={candidate.published_year} class="badge badge-sm badge-ghost">
                    {candidate.published_year}
                  </span>
                  <span :if={candidate.runtime_length_min} class="badge badge-sm badge-ghost">
                    {format_runtime(candidate.runtime_length_min)}
                  </span>
                  <span :if={candidate.series_primary} class="badge badge-sm badge-primary badge-soft">
                    {format_series(candidate.series_primary)}
                  </span>
                  <span :if={candidate.asin} class="badge badge-sm badge-outline opacity-70 font-mono">
                    {candidate.asin}
                  </span>
                </div>
              </div>

              <div class="self-center shrink-0 opacity-50">
                <.icon name="hero-chevron-right" class="size-5" />
              </div>
            </div>
          </button>
        </div>

        <div
          :if={@selected_result}
          id="metadata-diff-panel"
          class="card bg-base-200/60 border border-base-content/10"
        >
          <div class="card-body gap-5">
            <div class="flex flex-wrap items-start justify-between gap-4 border-b border-base-content/10 pb-4">
              <div class="flex items-center gap-4 min-w-0">
                <div class="w-16 h-16 rounded-lg overflow-hidden bg-neutral shrink-0">
                  <img
                    :if={@selected_result.cover_url}
                    src={@selected_result.cover_url}
                    alt={@selected_result.title}
                    class="size-full object-cover"
                  />
                  <div
                    :if={!@selected_result.cover_url}
                    class="size-full flex items-center justify-center text-neutral-content"
                  >
                    <.icon name="hero-book-open" class="size-6 opacity-50" />
                  </div>
                </div>
                <div class="min-w-0">
                  <h2 class="font-bold text-lg leading-tight truncate">
                    {@selected_result.title}
                  </h2>
                  <p :if={Result.author(@selected_result)} class="text-sm opacity-70 truncate">
                    {Result.author(@selected_result)}
                  </p>
                  <p :if={@selected_result.asin} class="text-xs font-mono opacity-55 mt-0.5">
                    {@selected_result.asin}
                  </p>
                </div>
              </div>

              <div class="flex flex-wrap items-center gap-1.5">
                <button
                  :if={length(@candidates) > 1}
                  id="change-match-btn"
                  type="button"
                  phx-click="clear_selection"
                  class="btn btn-ghost btn-xs"
                >
                  Change match
                </button>
                <button
                  id="select-missing-fields-btn"
                  type="button"
                  phx-click="select_preset"
                  phx-value-preset="missing"
                  class="btn btn-ghost btn-xs"
                >
                  Missing only
                </button>
                <button
                  id="select-all-fields-btn"
                  type="button"
                  phx-click="select_preset"
                  phx-value-preset="all"
                  class="btn btn-ghost btn-xs"
                >
                  Select all
                </button>
                <button
                  id="select-none-fields-btn"
                  type="button"
                  phx-click="select_preset"
                  phx-value-preset="none"
                  class="btn btn-ghost btn-xs"
                >
                  Clear
                </button>
              </div>
            </div>

            <.form
              for={@apply_form}
              id="metadata-apply-form"
              phx-change="update_selected"
              phx-submit="apply"
            >
              <input type="hidden" name="fields[]" value="" />

              <div class="divide-y divide-base-content/10">
                <label
                  :for={row <- @diff_rows}
                  id={"diff-row-#{row.key}"}
                  class="flex items-start gap-3 py-3 cursor-pointer hover:bg-base-content/5 px-2 -mx-2 rounded-lg transition"
                >
                  <input
                    id={"diff-checkbox-#{row.key}"}
                    type="checkbox"
                    name="fields[]"
                    value={row.key}
                    checked={MapSet.member?(@selected_fields, row.key)}
                    class="checkbox checkbox-primary checkbox-sm mt-0.5 shrink-0"
                  />

                  <div class="min-w-0 flex-1">
                    <div class="flex items-center gap-2">
                      <span class="text-sm font-semibold">{row.label}</span>
                      <span :if={row.same?} class="badge badge-xs badge-ghost">Matches</span>
                      <span :if={row.missing?} class="badge badge-xs badge-info badge-soft">New</span>
                    </div>

                    <%= case row.field do %>
                      <% :cover -> %>
                        <div class="flex items-center gap-4 mt-2">
                          <div class="flex flex-col items-center gap-1">
                            <div class="w-16 h-16 rounded-lg overflow-hidden bg-neutral border border-base-content/10">
                              <img
                                :if={row.current}
                                src={Library.presigned_url(row.current)}
                                alt="Current cover"
                                class="size-full object-cover"
                                crossorigin="anonymous"
                              />
                              <div
                                :if={!row.current}
                                class="size-full flex items-center justify-center text-neutral-content"
                              >
                                <.icon name="hero-photo" class="size-5 opacity-40" />
                              </div>
                            </div>
                            <span class="text-[11px] opacity-55">Current</span>
                          </div>

                          <.icon name="hero-arrow-right" class="size-4 opacity-40 shrink-0" />

                          <div class="flex flex-col items-center gap-1">
                            <div class="w-16 h-16 rounded-lg overflow-hidden bg-neutral border border-base-content/10">
                              <img
                                src={row.proposed}
                                alt="Matched cover"
                                class="size-full object-cover"
                              />
                            </div>
                            <span class="text-[11px] opacity-55">Matched</span>
                          </div>
                        </div>
                      <% field when field in [:series_primary, :series_secondary] -> %>
                        <div class="text-sm mt-0.5">
                          <span :if={row.same?} class="opacity-65">
                            Already in {row.proposed.name}
                          </span>
                          <span :if={!row.same?}>
                            Add to <span class="font-medium">{format_series(row.proposed)}</span>
                          </span>
                        </div>
                      <% _ -> %>
                        <div class="grid grid-cols-1 md:grid-cols-2 gap-2 mt-1 text-sm">
                          <div class="opacity-60 break-words">
                            <span class="text-[11px] uppercase tracking-wide opacity-70 block">
                              Current
                            </span>
                            <span class="line-clamp-3">
                              {format_diff_value(row.current) || "—"}
                            </span>
                          </div>
                          <div class="break-words">
                            <span class="text-[11px] uppercase tracking-wide opacity-55 block">
                              Matched
                            </span>
                            <span class="line-clamp-3">{format_diff_value(row.proposed)}</span>
                          </div>
                        </div>
                    <% end %>
                  </div>
                </label>
              </div>

              <div class="flex flex-wrap items-center justify-end gap-2 pt-5 mt-2 border-t border-base-content/10">
                <.link navigate={@return_to} class="btn btn-ghost">Cancel</.link>

                <button
                  :if={@queue_mode? && @next_book}
                  id="apply-and-return-btn"
                  type="button"
                  phx-click="apply_and_return"
                  class="btn btn-outline"
                  disabled={@applying? || MapSet.size(@selected_fields) == 0}
                >
                  Apply &amp; Return
                </button>

                <.button
                  id="apply-metadata-btn"
                  type="submit"
                  variant="primary"
                  disabled={@applying? || MapSet.size(@selected_fields) == 0}
                >
                  <span :if={@applying?} class="loading loading-spinner loading-xs" />
                  <span>
                    <%= cond do %>
                      <% @applying? -> %>
                        Applying...
                      <% @queue_mode? && @next_book -> %>
                        Apply &amp; Next
                      <% true -> %>
                        Apply Selected
                    <% end %>
                  </span>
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
  def handle_event("validate_search", %{"search" => search_params}, socket) do
    {:noreply, assign(socket, :search_form, to_form(search_params, as: :search))}
  end

  @impl true
  def handle_event("search", %{"search" => search_params}, socket) do
    asin = String.trim(Map.get(search_params, "asin", ""))
    title = String.trim(Map.get(search_params, "title", ""))
    author = String.trim(Map.get(search_params, "author", ""))
    region = Map.get(search_params, "region", "us")

    if asin == "" and title == "" and author == "" do
      {:noreply,
       socket
       |> assign(:search_form, to_form(search_params, as: :search))
       |> assign(:search_error, "Enter a title, author, or ASIN")}
    else
      query = %{
        asin: asin,
        title: title,
        author: author,
        region: region
      }

      socket =
        socket
        |> assign(:search_form, to_form(search_params, as: :search))
        |> assign(:searching?, true)
        |> assign(:searched?, true)
        |> assign(:search_error, nil)
        |> assign(:candidates, [])
        |> assign(:selected_result, nil)
        |> assign(:diff_rows, [])
        |> assign(:selected_fields, MapSet.new())
        |> start_async(:metadata_search, fn -> Metadata.search(query) end)

      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("select_candidate", %{"asin" => asin}, socket) do
    case Enum.find(socket.assigns.candidates, &(&1.asin == asin)) do
      %Result{} = result ->
        {:noreply, select_candidate(socket, result)}

      nil ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("clear_selection", _params, socket) do
    {:noreply,
     socket
     |> assign(:selected_result, nil)
     |> assign(:diff_rows, [])
     |> assign(:selected_fields, MapSet.new())}
  end

  @impl true
  def handle_event("update_selected", params, socket) do
    fields =
      params
      |> Map.get("fields", [])
      |> Enum.reject(&(&1 == ""))
      |> MapSet.new()

    {:noreply, assign(socket, :selected_fields, fields)}
  end

  @impl true
  def handle_event("select_preset", %{"preset" => preset}, socket) do
    rows = socket.assigns.diff_rows

    selected =
      case preset do
        "all" ->
          rows |> Enum.reject(& &1.same?) |> Enum.map(& &1.key) |> MapSet.new()

        "missing" ->
          rows |> Enum.filter(& &1.default_selected?) |> Enum.map(& &1.key) |> MapSet.new()

        _ ->
          MapSet.new()
      end

    {:noreply, assign(socket, :selected_fields, selected)}
  end

  @impl true
  def handle_event("apply", params, socket) do
    selected =
      case Map.fetch(params, "fields") do
        {:ok, fields} when is_list(fields) ->
          fields |> Enum.reject(&(&1 == "")) |> MapSet.new()

        _ ->
          socket.assigns.selected_fields
      end

    after_action =
      if socket.assigns.queue_mode? && socket.assigns.next_book, do: :next, else: :return

    start_apply(socket, selected, after_action)
  end

  @impl true
  def handle_event("apply_and_return", _params, socket) do
    start_apply(socket, socket.assigns.selected_fields, :return)
  end

  @impl true
  def handle_async(:metadata_search, {:ok, {:ok, results}}, socket) do
    socket =
      socket
      |> assign(:searching?, false)
      |> assign(:candidates, results)

    socket =
      case results do
        [single] -> select_candidate(socket, single)
        _ -> socket
      end

    {:noreply, socket}
  end

  @impl true
  def handle_async(:metadata_search, {:ok, {:error, reason}}, socket) do
    {:noreply,
     socket
     |> assign(:searching?, false)
     |> assign(:search_error, format_lookup_error(reason))}
  end

  @impl true
  def handle_async(:metadata_search, {:exit, _reason}, socket) do
    {:noreply,
     socket
     |> assign(:searching?, false)
     |> assign(:search_error, "Metadata lookup failed")}
  end

  @impl true
  def handle_async(:apply_metadata, {:ok, {:ok, _updated_book}}, socket) do
    destination =
      case {socket.assigns.apply_after, socket.assigns.next_book} do
        {:next, %Book{} = next_book} ->
          queue_match_path(next_book.id, socket.assigns.return_to)

        _ ->
          socket.assigns.return_to
      end

    {:noreply,
     socket
     |> assign(:applying?, false)
     |> put_flash(:info, "Metadata updated")
     |> push_navigate(to: destination)}
  end

  @impl true
  def handle_async(:apply_metadata, {:ok, {:error, reason}}, socket) do
    {:noreply,
     socket
     |> assign(:applying?, false)
     |> put_flash(:error, format_apply_error(reason))}
  end

  @impl true
  def handle_async(:apply_metadata, {:exit, _reason}, socket) do
    {:noreply,
     socket
     |> assign(:applying?, false)
     |> put_flash(:error, "Could not apply metadata")}
  end

  defp start_apply(socket, selected, after_action) do
    case {socket.assigns.selected_result, MapSet.size(selected)} do
      {%Result{} = result, size} when size > 0 ->
        book = socket.assigns.book
        fields = MapSet.to_list(selected)

        socket =
          socket
          |> assign(:selected_fields, selected)
          |> assign(:applying?, true)
          |> assign(:apply_after, after_action)
          |> start_async(:apply_metadata, fn -> Metadata.apply_to_book(book, result, fields) end)

        {:noreply, socket}

      _ ->
        {:noreply, socket}
    end
  end

  defp select_candidate(socket, %Result{} = result) do
    diff_rows = Metadata.diff_fields(socket.assigns.book, result)

    default_selected =
      diff_rows
      |> Enum.filter(& &1.default_selected?)
      |> Enum.map(& &1.key)
      |> MapSet.new()

    socket
    |> assign(:selected_result, result)
    |> assign(:diff_rows, diff_rows)
    |> assign(:selected_fields, default_selected)
  end

  defp format_diff_value(nil), do: nil
  defp format_diff_value(""), do: nil
  defp format_diff_value([]), do: nil
  defp format_diff_value(list) when is_list(list), do: Enum.join(list, ", ")
  defp format_diff_value(val), do: to_string(val)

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

  defp format_lookup_error(:invalid_asin), do: "Invalid ASIN format"
  defp format_lookup_error(:rate_limited), do: "Rate limited by provider — try again shortly"
  defp format_lookup_error({:http_error, status}), do: "Provider returned HTTP #{status}"
  defp format_lookup_error(_), do: "Metadata lookup failed"

  defp format_apply_error({:cover_download_failed, _}), do: "Could not download cover image"
  defp format_apply_error(_), do: "Could not update book metadata"

  defp queue_match_path(book_id, return_to) do
    ~p"/library/books/#{book_id}/match?#{%{return_to: return_to, queue: "1"}}"
  end

  defp safe_return_to(path, default) when is_binary(path) do
    if String.starts_with?(path, "/library") and not String.starts_with?(path, "//") do
      path
    else
      default
    end
  end

  defp safe_return_to(_, default), do: default

  defp parse_id(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer > 0 -> {:ok, integer}
      _ -> :error
    end
  end

  defp parse_id(value) when is_integer(value) and value > 0, do: {:ok, value}
  defp parse_id(_), do: :error
end

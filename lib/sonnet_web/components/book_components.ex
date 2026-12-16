defmodule SonnetWeb.BookComponents do
  use Phoenix.Component
  use SonnetWeb, :verified_routes
  import SonnetWeb.CoreComponents
  alias Sonnet.Library
  alias Sonnet.Library.Collection

  @doc """
  Renders a square cover thumbnail with an icon fallback when no cover is present.
  """
  attr :src, :string, default: nil
  attr :alt, :string, default: ""
  attr :class, :string, default: "w-12 h-12"
  attr :icon_class, :string, default: "size-5 opacity-50"
  attr :external, :boolean, default: false

  def cover_thumb(assigns) do
    ~H"""
    <span class={["block shrink-0 rounded-lg overflow-hidden bg-neutral relative", @class]}>
      <img
        :if={@src}
        src={@src}
        alt={@alt}
        class="size-full object-cover"
        crossorigin={unless @external, do: "anonymous"}
        referrerpolicy={if @external, do: "no-referrer"}
        loading={if @external, do: "lazy"}
      />
      <span
        :if={!@src}
        class="size-full flex items-center justify-center text-neutral-content"
      >
        <.icon name="hero-book-open" class={@icon_class} />
      </span>
    </span>
    """
  end

  @doc """
  Renders a warning banner when the AudiobookDB API key is not configured.
  """
  attr :configured, :boolean, required: true

  def metadata_api_key_alert(assigns) do
    ~H"""
    <div
      :if={!@configured}
      id="metadata-missing-api-key"
      role="alert"
      class="alert alert-warning alert-soft"
    >
      <.icon name="hero-key" class="size-5 shrink-0" />
      <span>
        Set <code class="font-mono text-xs">SONNET_AUDIOBOOKDB_API_KEY</code>
        to enable AudiobookDB metadata lookup.
      </span>
    </div>
    """
  end

  @doc """
  Renders the Continue Listening wrapping grid for in-progress books.
  """
  attr :books, :list, required: true

  def continue_listening_strip(assigns) do
    ~H"""
    <section :if={@books != []} id="continue-listening" class="mb-8 px-2">
      <h2 class="text-xs font-bold uppercase tracking-wider opacity-60 mb-3">
        Continue Listening
      </h2>
      <div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4 gap-3">
        <div
          :for={book <- @books}
          id={"continue-book-#{book.id}"}
          class="relative flex items-center gap-3 p-2.5 rounded-xl bg-base-200 hover:bg-base-300/80 border border-base-content/5 hover:border-primary/40 transition group"
        >
          <.link
            navigate={~p"/player/#{book.id}"}
            class="flex items-center gap-3 min-w-0 flex-1 focus:outline-none"
          >
            <.cover_thumb
              src={Library.presigned_url(book.cover_s3_key)}
              alt={book.title}
              icon_class="size-5"
            />

            <div class="min-w-0 flex-1 pr-12">
              <p class="text-sm font-semibold truncate group-hover:text-primary transition-colors">
                {book.title}
              </p>
              <p class="text-xs opacity-65 truncate">
                {book.location_label || book.author || "In progress"}
              </p>
              <div class="flex items-center gap-2 mt-1.5">
                <progress
                  class="progress progress-primary h-1.5 flex-1"
                  value={book.progress_percent}
                  max="100"
                />
                <span :if={book.progress_percent > 0} class="text-[11px] font-medium opacity-70">
                  {book.progress_percent}%
                </span>
              </div>
            </div>
          </.link>

          <div class="absolute top-2 right-2 flex items-center gap-0.5 opacity-0 transition-opacity group-hover:opacity-100 group-focus-within:opacity-100 [@media(hover:none)]:opacity-100">
            <button
              id={"continue-complete-#{book.id}"}
              type="button"
              phx-click="mark_complete"
              phx-value-id={book.id}
              class="btn btn-ghost btn-xs btn-circle text-base-content/70 hover:text-success"
              title="Mark as Completed"
              aria-label={"Mark #{book.title} as Completed"}
            >
              <.icon name="hero-check-circle" class="size-4" />
            </button>
            <button
              id={"continue-remove-#{book.id}"}
              type="button"
              phx-click="remove_continue"
              phx-value-id={book.id}
              class="btn btn-ghost btn-xs btn-circle text-base-content/70 hover:text-error"
              title="Remove from Continue Listening"
              aria-label={"Remove #{book.title} from Continue Listening"}
            >
              <.icon name="hero-x-mark" class="size-4" />
            </button>
          </div>
        </div>
      </div>
    </section>
    """
  end

  @doc """
  Renders a book card in a square aspect ratio.
  """
  attr :id, :string, required: true
  attr :book, :any, required: true
  attr :can_manage, :boolean, default: false
  attr :sequence, :string, default: nil
  attr :subtitle_override, :string, default: nil
  attr :edit_path, :string, default: nil

  def book_card(assigns) do
    assigns =
      assigns
      |> assign_new(:resolved_edit_path, fn ->
        assigns.edit_path || ~p"/library/books/#{assigns.book.id}/edit"
      end)
      |> assign(
        :subtitle_text,
        assigns.subtitle_override || assigns.book.location_label || assigns.book.author
      )

    ~H"""
    <div
      id={@id}
      tabindex="0"
      class="flex flex-col gap-2 transition-transform group hover:-translate-y-0.5 [@media(hover:none)]:focus:-translate-y-0.5 focus-visible:-translate-y-0.5 focus:outline-none"
    >
      <figure class="aspect-square relative overflow-hidden rounded-xl bg-base-200 shadow-lg border border-base-content/10">
        <img
          :if={@book.cover_s3_key}
          src={Library.presigned_url(@book.cover_s3_key)}
          alt={@book.title}
          class="size-full object-cover"
          crossorigin="anonymous"
        />
        <div
          :if={!@book.cover_s3_key}
          class="size-full flex items-center justify-center bg-neutral text-neutral-content"
        >
          <.icon name="hero-book-open" class="size-12" />
        </div>

        <div
          :if={is_binary(@sequence) && @sequence != ""}
          class="badge badge-neutral badge-sm absolute top-2 left-2 z-10 font-semibold shadow bg-black/75 text-white border-0"
        >
          #{@sequence}
        </div>

        <div class="absolute inset-0 bg-black/40 opacity-0 transition-opacity flex items-center justify-center group-hover:opacity-100 [@media(hover:none)]:group-focus:opacity-100 group-focus-visible:opacity-100 group-has-focus-visible:opacity-100">
          <.link
            navigate={~p"/player/#{@book.id}"}
            class="text-white hover:scale-110 transition-transform focus:outline-none focus-visible:ring-2 focus-visible:ring-white rounded-full"
            aria-label={"Play #{@book.title}"}
          >
            <.icon name="hero-play-circle" class="size-16" />
          </.link>
        </div>

        <div class="absolute top-2 right-2 z-10 flex gap-1.5">
          <%= if @can_manage do %>
            <.link
              id={"edit-book-#{@book.id}"}
              navigate={@resolved_edit_path}
              class="text-white/80 hover:text-white opacity-0 transition-opacity group-hover:opacity-100 [@media(hover:none)]:group-focus:opacity-100 group-focus-visible:opacity-100 group-has-focus-visible:opacity-100 focus:outline-none"
              title="Edit Book"
              aria-label="Edit Book"
            >
              <.icon name="hero-pencil" class="size-7 drop-shadow" />
            </.link>
            <button
              id={"delete-book-#{@book.id}"}
              type="button"
              phx-click="delete_book"
              phx-value-id={@book.id}
              data-confirm="Are you sure you want to delete this book? This action cannot be undone."
              class="cursor-pointer text-error hover:text-error/80 opacity-0 transition-opacity group-hover:opacity-100 [@media(hover:none)]:group-focus:opacity-100 group-focus-visible:opacity-100 group-has-focus-visible:opacity-100 focus:outline-none"
              title="Delete Book"
              aria-label="Delete Book"
            >
              <.icon name="hero-trash" class="size-7 drop-shadow" />
            </button>
          <% end %>

          <button
            :if={!@book.is_completed}
            type="button"
            phx-click="mark_complete"
            phx-value-id={@book.id}
            class="cursor-pointer text-white/80 hover:text-white opacity-0 transition-opacity group-hover:opacity-100 [@media(hover:none)]:group-focus:opacity-100 group-focus-visible:opacity-100 group-has-focus-visible:opacity-100 focus:outline-none"
            title="Mark as Completed"
            aria-label="Mark as Completed"
          >
            <.icon name="hero-check-circle" class="size-7 drop-shadow" />
          </button>
          <button
            :if={@book.is_completed}
            type="button"
            phx-click="mark_incomplete"
            phx-value-id={@book.id}
            class="cursor-pointer text-secondary bg-base-200 rounded-full hover:scale-110 transition-transform focus:outline-none"
            title="Mark as Incomplete"
            aria-label="Mark as Incomplete"
          >
            <.icon name="hero-check-circle-solid" class="size-7" />
          </button>
        </div>

        <div
          :if={!@book.is_completed && @book.progress_percent > 0}
          class="absolute inset-x-0 bottom-0 h-1 bg-black/40"
        >
          <div class="h-full bg-primary" style={"width: #{@book.progress_percent}%"} />
        </div>
      </figure>

      <div class="px-0.5">
        <h3 class="font-semibold text-sm leading-snug line-clamp-2">{@book.title}</h3>
        <p :if={@subtitle_text} class="text-xs opacity-65 truncate mt-0.5">{@subtitle_text}</p>
      </div>
    </div>
    """
  end

  @doc """
  Renders a uniform 2×2 mosaic (or custom cover) card for any Collection.
  """
  attr :id, :string, required: true
  attr :collection, Collection, required: true
  attr :can_manage, :boolean, default: false
  attr :navigate_to, :string, default: nil
  attr :edit_path, :string, default: nil
  attr :sequence, :string, default: nil

  def collection_card(assigns) do
    custom_cover =
      if is_binary(assigns.collection.cover_s3_key) and assigns.collection.cover_s3_key != "" do
        assigns.collection.cover_s3_key
      end

    preview_keys = assigns.collection.preview_cover_s3_keys || []

    progress_pct =
      if assigns.collection.book_count > 0 do
        round(assigns.collection.completed_count / assigns.collection.book_count * 100)
      else
        0
      end

    assigns =
      assigns
      |> assign(:custom_cover, custom_cover)
      |> assign(:preview_keys, preview_keys)
      |> assign(:progress_pct, progress_pct)
      |> assign_new(:target_path, fn ->
        assigns.navigate_to || ~p"/library/collections/#{assigns.collection.id}"
      end)
      |> assign_new(:resolved_edit_path, fn ->
        assigns.edit_path ||
          ~p"/library/collections/#{assigns.collection.id}/edit?return_to=/library"
      end)
      |> assign(:subtitle_text, collection_subtitle(assigns.collection))

    ~H"""
    <div
      id={@id}
      tabindex="0"
      class="flex flex-col gap-2 transition-transform group hover:-translate-y-0.5 [@media(hover:none)]:focus:-translate-y-0.5 focus-visible:-translate-y-0.5 focus:outline-none"
    >
      <figure class="aspect-square relative overflow-hidden rounded-xl bg-base-200 shadow-lg border border-base-content/10">
        <.link
          navigate={@target_path}
          class="block size-full focus:outline-none"
          aria-label={"Open #{@collection.name}"}
        >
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
              <div class="size-full flex items-center justify-center bg-neutral text-neutral-content">
                <.icon name="hero-squares-2x2" class="size-12" />
              </div>
          <% end %>
        </.link>

        <div class="badge badge-sm absolute top-2 left-2 z-10 shadow font-semibold bg-black/75 text-white border-0 pointer-events-none">
          {if is_binary(@sequence) && @sequence != "",
            do: "##{@sequence} · #{book_count_label(@collection.book_count)}",
            else: book_count_label(@collection.book_count)}
        </div>

        <div class="absolute top-2 right-2 z-10 flex gap-1.5">
          <%= if @can_manage do %>
            <.link
              id={"edit-collection-#{@collection.id}"}
              navigate={@resolved_edit_path}
              class="text-white/80 hover:text-white opacity-0 transition-opacity group-hover:opacity-100 [@media(hover:none)]:group-focus:opacity-100 group-focus-visible:opacity-100 group-has-focus-visible:opacity-100 focus:outline-none"
              title="Edit Collection"
              aria-label="Edit Collection"
            >
              <.icon name="hero-pencil" class="size-7 drop-shadow" />
            </.link>
            <button
              id={"delete-collection-#{@collection.id}"}
              type="button"
              phx-click="delete_collection"
              phx-value-id={@collection.id}
              data-confirm="Delete this collection? Books inside will remain in your library."
              class="cursor-pointer text-error hover:text-error/80 opacity-0 transition-opacity group-hover:opacity-100 [@media(hover:none)]:group-focus:opacity-100 group-focus-visible:opacity-100 group-has-focus-visible:opacity-100 focus:outline-none"
              title="Delete Collection"
              aria-label="Delete Collection"
            >
              <.icon name="hero-trash" class="size-7 drop-shadow" />
            </button>
          <% end %>

          <%= if @collection.book_count > 0 do %>
            <button
              :if={!@collection.is_completed}
              id={"complete-collection-#{@collection.id}"}
              type="button"
              phx-click="mark_collection_complete"
              phx-value-id={@collection.id}
              class="cursor-pointer text-white/80 hover:text-white opacity-0 transition-opacity group-hover:opacity-100 [@media(hover:none)]:group-focus:opacity-100 group-focus-visible:opacity-100 group-has-focus-visible:opacity-100 focus:outline-none"
              title="Mark Collection Completed"
              aria-label="Mark Collection Completed"
            >
              <.icon name="hero-check-circle" class="size-7 drop-shadow" />
            </button>
            <button
              :if={@collection.is_completed}
              id={"incomplete-collection-#{@collection.id}"}
              type="button"
              phx-click="mark_collection_incomplete"
              phx-value-id={@collection.id}
              class="cursor-pointer text-secondary bg-base-200 rounded-full hover:scale-110 transition-transform focus:outline-none"
              title="Mark Collection Incomplete"
              aria-label="Mark Collection Incomplete"
            >
              <.icon name="hero-check-circle-solid" class="size-7" />
            </button>
          <% end %>
        </div>

        <div
          :if={!@collection.is_completed && @progress_pct > 0}
          class="absolute inset-x-0 bottom-0 h-1 bg-black/40 pointer-events-none"
        >
          <div class="h-full bg-primary" style={"width: #{@progress_pct}%"} />
        </div>
      </figure>

      <.link navigate={@target_path} class="px-0.5 focus:outline-none">
        <h3 class="font-semibold text-sm leading-snug line-clamp-2 group-hover:text-primary transition-colors">
          {@collection.name}
        </h3>
        <p :if={@subtitle_text} class="text-xs opacity-65 truncate mt-0.5">
          {@subtitle_text}
        </p>
      </.link>
    </div>
    """
  end

  defp book_count_label(0), do: "Empty"
  defp book_count_label(1), do: "1 book"
  defp book_count_label(n), do: "#{n} books"

  defp collection_subtitle(%Collection{author: author}) when is_binary(author) and author != "",
    do: author

  defp collection_subtitle(%Collection{item_count: 0}), do: nil
  defp collection_subtitle(%Collection{item_count: 1}), do: "1 item"
  defp collection_subtitle(%Collection{item_count: n}), do: "#{n} items"
end

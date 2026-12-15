defmodule SonnetWeb.UploadComponents do
  @moduledoc """
  Reusable UI components for audiobook uploads and S3 bulk import.
  """

  use Phoenix.Component
  use SonnetWeb, :verified_routes

  import SonnetWeb.CoreComponents

  @doc """
  Renders the upload page header with a back link to the library.
  """
  def upload_header(assigns) do
    ~H"""
    <div class="flex items-center gap-4 pt-4 pb-2">
      <.link
        id="back-to-library-link"
        navigate={~p"/library"}
        class="btn btn-ghost btn-circle"
        title="Back to Library"
        aria-label="Back to Library"
      >
        <.icon name="hero-arrow-left" class="size-5" />
      </.link>
      <h1 class="text-3xl font-bold tracking-tight">Upload Book</h1>
    </div>
    """
  end

  @doc """
  Renders URL-backed DaisyUI tabs for switching between upload modes.
  """
  attr :active, :atom, required: true, values: [:single, :multi, :bulk]

  def mode_tabs(assigns) do
    ~H"""
    <div id="upload-mode-tabs" role="tablist" class="tabs tabs-box w-full">
      <.link
        id="tab-single-upload"
        patch={~p"/upload"}
        role="tab"
        aria-selected={to_string(@active == :single)}
        class={["tab flex-1 gap-2", @active == :single && "tab-active"]}
      >
        <.icon name="hero-musical-note" class="size-4" />
        <span>Single File</span>
      </.link>

      <.link
        id="tab-multi-upload"
        patch={~p"/upload/chapters"}
        role="tab"
        aria-selected={to_string(@active == :multi)}
        class={["tab flex-1 gap-2", @active == :multi && "tab-active"]}
      >
        <.icon name="hero-queue-list" class="size-4" />
        <span>Multi-File</span>
      </.link>

      <.link
        id="tab-bulk-upload"
        patch={~p"/upload/s3"}
        role="tab"
        aria-selected={to_string(@active == :bulk)}
        class={["tab flex-1 gap-2", @active == :bulk && "tab-active"]}
      >
        <.icon name="hero-cloud-arrow-down" class="size-4" />
        <span>S3 Import</span>
      </.link>
    </div>
    """
  end

  @doc """
  Renders a drag-and-drop file picker for a LiveView upload config.
  """
  attr :id, :string, required: true
  attr :upload, :map, required: true
  attr :label, :string, required: true
  attr :formats, :string, required: true

  def audio_dropzone(assigns) do
    ~H"""
    <div id={@id} class="space-y-3" phx-drop-target={@upload.ref}>
      <label
        for={@upload.ref}
        class="flex flex-col items-center justify-center gap-2 rounded-box border-2 border-dashed border-base-content/20 bg-base-100/60 px-6 py-8 text-center cursor-pointer transition-colors hover:border-primary/60 hover:bg-base-100 focus-within:border-primary focus-within:ring-2 focus-within:ring-primary/30"
      >
        <.icon name="hero-arrow-up-tray" class="size-8 text-primary" />
        <span class="text-base font-medium">{@label}</span>
        <span class="text-xs text-base-content/60">{@formats}</span>
        <.live_file_input upload={@upload} class="sr-only" />
      </label>

      <div
        :for={err <- upload_errors(@upload)}
        role="alert"
        class="alert alert-error alert-soft text-sm"
      >
        <.icon name="hero-exclamation-circle" class="size-5 shrink-0" />
        <span>{error_to_string(err)}</span>
      </div>
    </div>
    """
  end

  @doc """
  Renders the selected upload entries with progress bars, errors, and cancel controls.
  """
  attr :id, :string, required: true
  attr :upload, :map, required: true
  attr :entries, :list, required: true
  attr :upload_name, :string, required: true
  attr :numbered?, :boolean, default: false

  def upload_entry_list(assigns) do
    total_size = Enum.reduce(assigns.entries, 0, fn entry, acc -> acc + entry.client_size end)
    assigns = assign(assigns, :total_size, total_size)

    ~H"""
    <div
      :if={@entries != []}
      id={@id}
      class="rounded-box border border-base-content/10 bg-base-100 overflow-hidden"
    >
      <div
        :if={@numbered?}
        class="flex items-center justify-between px-4 py-2 bg-base-200/70 border-b border-base-content/10 text-xs text-base-content/70"
      >
        <span>
          {length(@entries)} {if(length(@entries) == 1, do: "file", else: "files")} · {format_bytes(
            @total_size
          )}
        </span>
        <button
          id={"#{@id}-clear"}
          type="button"
          phx-click="clear_uploads"
          phx-value-upload={@upload_name}
          class="btn btn-ghost btn-xs"
        >
          Clear
        </button>
      </div>

      <ul class="list max-h-72 overflow-y-auto">
        <li
          :for={{entry, idx} <- Enum.with_index(@entries, 1)}
          id={"upload-entry-#{entry.ref}"}
          class="list-row items-center py-2.5"
        >
          <span
            :if={@numbered?}
            class="font-mono text-xs text-base-content/50 w-6 text-right tabular-nums"
          >
            {format_index(idx)}
          </span>

          <div class="list-col-grow min-w-0">
            <div class="flex items-center justify-between gap-2">
              <span class="text-sm font-medium truncate">{entry.client_name}</span>
              <span class="text-xs text-base-content/60 shrink-0 tabular-nums">
                {format_bytes(entry.client_size)}
              </span>
            </div>

            <div :if={entry.progress > 0} class="mt-1.5 flex items-center gap-2">
              <progress
                class="progress progress-primary h-1.5 grow"
                value={entry.progress}
                max="100"
              >
                {entry.progress}%
              </progress>
              <span class="text-xs text-base-content/60 tabular-nums">{entry.progress}%</span>
            </div>

            <p
              :for={err <- upload_errors(@upload, entry)}
              class="mt-1 text-xs text-error flex items-center gap-1"
            >
              <.icon name="hero-exclamation-circle" class="size-4 shrink-0" />
              <span>{error_to_string(err)}</span>
            </p>
          </div>

          <button
            id={"cancel-upload-#{entry.ref}"}
            type="button"
            phx-click="cancel_upload"
            phx-value-upload={@upload_name}
            phx-value-ref={entry.ref}
            class="btn btn-ghost btn-xs btn-circle"
            aria-label={"Remove #{entry.client_name}"}
          >
            <.icon name="hero-x-mark" class="size-4" />
          </button>
        </li>
      </ul>
    </div>
    """
  end

  @doc """
  Renders the shared optional book metadata inputs.
  """
  attr :form, Phoenix.HTML.Form, required: true

  def metadata_fields(assigns) do
    ~H"""
    <div class="grid grid-cols-1 sm:grid-cols-2 gap-x-4">
      <.input field={@form[:title]} type="text" label="Title (optional)" />
      <.input field={@form[:author]} type="text" label="Author (optional)" />
      <div class="sm:col-span-2">
        <.input field={@form[:narrator]} type="text" label="Narrator (optional)" />
      </div>
      <div class="sm:col-span-2">
        <.input field={@form[:description]} type="textarea" label="Description (optional)" rows="3" />
      </div>
    </div>
    """
  end

  @doc """
  Renders the S3 bulk key import form.
  """
  attr :form, Phoenix.HTML.Form, required: true
  attr :key_count, :integer, required: true

  def bulk_import_form(assigns) do
    ~H"""
    <.form
      for={@form}
      id="bulk-upload-form"
      phx-change="validate_bulk"
      phx-submit="save_bulk"
      class="flex flex-col gap-4"
    >
      <.input
        field={@form[:keys]}
        type="textarea"
        label="Relative S3 Keys (one per line)"
        placeholder={"incoming/file1.m4b\nincoming/file2.m4b"}
        rows="10"
        class="w-full textarea font-mono text-sm"
      />

      <div class="flex justify-end">
        <.button
          id="bulk-upload-submit"
          type="submit"
          variant="primary"
          disabled={@key_count == 0}
          phx-disable-with="Importing..."
        >
          {if(@key_count > 0,
            do: "Import #{@key_count} #{pluralize_file(@key_count)}",
            else: "Import"
          )}
        </.button>
      </div>
    </.form>
    """
  end

  defp pluralize_file(1), do: "File"
  defp pluralize_file(_), do: "Files"

  defp format_index(index) when index < 10, do: "0#{index}"
  defp format_index(index), do: to_string(index)

  defp format_bytes(bytes) when bytes >= 1_073_741_824 do
    "#{Float.round(bytes / 1_073_741_824, 2)} GB"
  end

  defp format_bytes(bytes) when bytes >= 1_048_576 do
    "#{Float.round(bytes / 1_048_576, 1)} MB"
  end

  defp format_bytes(bytes) when bytes >= 1_024 do
    "#{Float.round(bytes / 1_024, 1)} KB"
  end

  defp format_bytes(bytes), do: "#{bytes} B"

  defp error_to_string(:too_large), do: "File is too large (max 5 GB)"
  defp error_to_string(:too_many_files), do: "Too many files selected"
  defp error_to_string(:not_accepted), do: "Unsupported file type"
  defp error_to_string(:external_client_failure), do: "Upload to storage failed"
  defp error_to_string(_), do: "Upload failed"
end

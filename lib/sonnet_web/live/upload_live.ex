defmodule SonnetWeb.UploadLive do
  use SonnetWeb, :live_view

  import SonnetWeb.UploadComponents

  alias Sonnet.Ingestion

  @max_file_size 5_000_000_000

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> allow_upload(:single_audio,
        accept: ~w(.m4b .m4a),
        max_entries: 1,
        max_file_size: @max_file_size,
        external: &Ingestion.presign_upload/2
      )
      |> allow_upload(:multi_audio,
        accept: ~w(.mp3),
        max_entries: 500,
        max_file_size: @max_file_size,
        external: &Ingestion.presign_upload/2
      )
      |> assign(:metadata_form, to_form(Ingestion.default_metadata(), as: :book))
      |> assign(:bulk_form, to_form(%{"keys" => ""}, as: :bulk))
      |> assign(:bulk_key_count, 0)

    {:ok, socket}
  end

  @impl true
  def handle_params(_params, _url, socket) do
    action = socket.assigns.live_action

    socket =
      socket
      |> cancel_inactive_uploads(action)
      |> assign(:page_title, page_title(action))

    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-3xl flex flex-col gap-6 pb-8">
        <.upload_header />
        <.mode_tabs active={@live_action} />

        <div class="card bg-base-200/60 border border-base-content/10">
          <div class="card-body gap-6">
            <%= case @live_action do %>
              <% :single -> %>
                <.form
                  for={@metadata_form}
                  id="single-upload-form"
                  phx-change="validate_metadata"
                  phx-submit="save_single"
                  class="flex flex-col gap-5"
                >
                  <.audio_dropzone
                    id="single-dropzone"
                    upload={@uploads.single_audio}
                    label="Drop an audiobook file or click to browse"
                    formats=".m4b, .m4a"
                  />

                  <.upload_entry_list
                    id="single-upload-entries"
                    upload={@uploads.single_audio}
                    entries={@uploads.single_audio.entries}
                    upload_name="single_audio"
                  />

                  <.metadata_fields form={@metadata_form} />

                  <div class="flex justify-end">
                    <.button
                      id="single-upload-submit"
                      type="submit"
                      variant="primary"
                      disabled={!upload_ready?(@uploads.single_audio)}
                      phx-disable-with="Uploading..."
                    >
                      Upload
                    </.button>
                  </div>
                </.form>
              <% :multi -> %>
                <.form
                  for={@metadata_form}
                  id="multi-upload-form"
                  phx-change="validate_metadata"
                  phx-submit="save_multi"
                  class="flex flex-col gap-5"
                >
                  <.audio_dropzone
                    id="multi-dropzone"
                    upload={@uploads.multi_audio}
                    label="Drop MP3 chapter files or click to browse"
                    formats=".mp3 (up to 500 files)"
                  />

                  <.upload_entry_list
                    id="multi-upload-entries"
                    upload={@uploads.multi_audio}
                    entries={Ingestion.sort_entries_by_filename(@uploads.multi_audio.entries)}
                    upload_name="multi_audio"
                    numbered?={true}
                  />

                  <.metadata_fields form={@metadata_form} />

                  <div class="flex justify-end">
                    <.button
                      id="multi-upload-submit"
                      type="submit"
                      variant="primary"
                      disabled={!upload_ready?(@uploads.multi_audio)}
                      phx-disable-with="Uploading..."
                    >
                      Upload
                    </.button>
                  </div>
                </.form>
              <% :bulk -> %>
                <.bulk_import_form form={@bulk_form} key_count={@bulk_key_count} />
            <% end %>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def handle_event("validate_metadata", %{"book" => book_params}, socket) do
    {:noreply, assign(socket, :metadata_form, to_form(book_params, as: :book))}
  end

  @impl true
  def handle_event("validate_metadata", _params, socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_event("validate_bulk", %{"bulk" => %{"keys" => keys_string} = bulk_params}, socket) do
    key_count = keys_string |> Ingestion.parse_bulk_keys() |> length()

    socket =
      socket
      |> assign(:bulk_form, to_form(bulk_params, as: :bulk))
      |> assign(:bulk_key_count, key_count)

    {:noreply, socket}
  end

  @impl true
  def handle_event("cancel_upload", %{"upload" => upload_name, "ref" => ref}, socket) do
    case parse_upload_name(upload_name) do
      {:ok, name} -> {:noreply, cancel_upload(socket, name, ref)}
      :error -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("clear_uploads", %{"upload" => upload_name}, socket) do
    case parse_upload_name(upload_name) do
      {:ok, name} -> {:noreply, cancel_all_entries(socket, name)}
      :error -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("save_single", %{"book" => book_params}, socket) do
    uploaded_files =
      consume_uploaded_entries(socket, :single_audio, fn meta, entry ->
        {:ok, %{key: meta.key, client_name: entry.client_name}}
      end)

    case uploaded_files do
      [uploaded_file] ->
        case Ingestion.enqueue_single_file(
               uploaded_file.key,
               uploaded_file.client_name,
               book_params
             ) do
          {:ok, _job} ->
            socket =
              socket
              |> assign(:metadata_form, to_form(Ingestion.default_metadata(), as: :book))
              |> put_flash(:info, "Uploaded #{uploaded_file.client_name}")

            {:noreply, socket}

          {:error, _reason} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               "Failed to queue #{uploaded_file.client_name} for processing"
             )}
        end

      [] ->
        {:noreply, put_flash(socket, :error, "Please select a file to upload")}
    end
  end

  @impl true
  def handle_event("save_multi", %{"book" => book_params}, socket) do
    uploaded_files =
      consume_uploaded_entries(socket, :multi_audio, fn meta, entry ->
        {:ok, %{key: meta.key, client_name: entry.client_name}}
      end)
      |> Ingestion.sort_entries_by_filename()

    case uploaded_files do
      [] ->
        {:noreply, put_flash(socket, :error, "Please select at least one file")}

      files ->
        case Ingestion.enqueue_multi_file(files, book_params) do
          {:ok, _job} ->
            socket =
              socket
              |> assign(:metadata_form, to_form(Ingestion.default_metadata(), as: :book))
              |> put_flash(:info, "Queued #{length(files)} files for processing")

            {:noreply, socket}

          {:error, _reason} ->
            {:noreply, put_flash(socket, :error, "Failed to queue files for processing")}
        end
    end
  end

  @impl true
  def handle_event("save_bulk", %{"bulk" => %{"keys" => keys_string}}, socket) do
    case Ingestion.parse_bulk_keys(keys_string) do
      [] ->
        {:noreply, put_flash(socket, :error, "Please enter at least one S3 key")}

      keys ->
        results = Ingestion.enqueue_bulk_keys(keys)
        enqueued_count = Enum.count(results, &match?({:ok, _}, &1))
        failed_count = length(results) - enqueued_count

        socket =
          if failed_count == 0 do
            put_flash(socket, :info, "Started importing #{enqueued_count} files")
          else
            put_flash(
              socket,
              :error,
              "Queued #{enqueued_count} files, but #{failed_count} failed to enqueue"
            )
          end
          |> assign(:bulk_form, to_form(%{"keys" => ""}, as: :bulk))
          |> assign(:bulk_key_count, 0)

        {:noreply, socket}
    end
  end

  defp page_title(:single), do: "Upload Book"
  defp page_title(:multi), do: "Upload Multi-File Book"
  defp page_title(:bulk), do: "S3 Import"

  defp upload_ready?(upload) do
    upload.entries != [] and
      upload.errors == [] and
      Enum.all?(upload.entries, & &1.valid?)
  end

  defp parse_upload_name("single_audio"), do: {:ok, :single_audio}
  defp parse_upload_name("multi_audio"), do: {:ok, :multi_audio}
  defp parse_upload_name(_), do: :error

  defp cancel_inactive_uploads(socket, :single), do: cancel_all_entries(socket, :multi_audio)
  defp cancel_inactive_uploads(socket, :multi), do: cancel_all_entries(socket, :single_audio)

  defp cancel_inactive_uploads(socket, :bulk) do
    socket
    |> cancel_all_entries(:single_audio)
    |> cancel_all_entries(:multi_audio)
  end

  defp cancel_all_entries(socket, upload_name) do
    entries = socket.assigns.uploads[upload_name].entries

    Enum.reduce(entries, socket, fn entry, acc ->
      cancel_upload(acc, upload_name, entry.ref)
    end)
  end
end

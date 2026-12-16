defmodule SonnetWeb.Params do
  @moduledoc """
  Shared URL parameter parsing and redirect sanitization helpers for controllers and LiveViews.
  """

  @doc """
  Parses a positive integer ID from a string or integer parameter.
  """
  def parse_id(value) when is_integer(value) or is_binary(value) do
    case Ecto.Type.cast(:id, value) do
      {:ok, id} when is_integer(id) and id > 0 -> {:ok, id}
      _ -> :error
    end
  end

  def parse_id(_), do: :error

  @doc """
  Validates that `path` is a safe in-app `/library` return URL, otherwise returns `default`.
  """
  def safe_return_to(path, default \\ "/library")

  def safe_return_to(path, default) when is_binary(path) do
    with false <- String.contains?(path, ["\\", "\r", "\n"]),
         %URI{scheme: nil, host: nil, path: uri_path} when is_binary(uri_path) <- URI.parse(path),
         true <- uri_path == "/library" or String.starts_with?(uri_path, "/library/") do
      path
    else
      _ -> default
    end
  end

  def safe_return_to(_, default), do: default
end

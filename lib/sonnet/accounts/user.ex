defmodule Sonnet.Accounts.User do
  use Ecto.Schema
  import Ecto.Changeset

  schema "users" do
    field :sub, :string
    field :name, :string
    field :avatar_url, :string
    field :groups, {:array, :string}, default: []
    field :authenticated_at, :utc_datetime, virtual: true

    has_many :listen_progresses, Sonnet.Library.ListenProgress

    timestamps(type: :utc_datetime)
  end

  def oidc_changeset(user, attrs) do
    user
    |> cast(attrs, [:sub, :name, :avatar_url, :groups])
    |> normalize_groups()
    |> validate_required([:sub])
    |> unique_constraint(:sub)
  end

  defp normalize_groups(changeset) do
    case get_field(changeset, :groups) do
      nil ->
        put_change(changeset, :groups, [])

      groups when is_list(groups) ->
        normalized =
          groups
          |> Enum.filter(&(is_binary(&1) and &1 != ""))
          |> Enum.uniq()

        put_change(changeset, :groups, normalized)
    end
  end
end

defmodule Sonnet.Accounts.Scope do
  @moduledoc """
  Defines the scope of the caller to be used throughout the app.

  The `Sonnet.Accounts.Scope` allows public interfaces to receive
  information about the caller, such as if the call is initiated from an
  end-user, and if so, which user. Additionally, such a scope can carry fields
  such as "super user" or other privileges for use as authorization, or to
  ensure specific code paths can only be access for a given scope.

  It is useful for logging as well as for scoping pubsub subscriptions and
  broadcasts when a caller subscribes to an interface or performs a particular
  action.

  Feel free to extend the fields on this struct to fit the needs of
  growing application requirements.
  """

  alias Sonnet.Accounts.User

  defstruct user: nil

  @doc """
  Creates a scope for the given user.
  """
  def for_user(%User{} = user) do
    %__MODULE__{user: user}
  end

  def for_user(nil), do: %__MODULE__{user: nil}

  @doc """
  Returns the configured admin OIDC group names.
  """
  def admin_groups do
    Application.get_env(:sonnet, :admin_groups, [])
  end

  @doc """
  Returns true when admin restrictions are enabled (at least one admin group is configured).
  """
  def admin_restrictions_enabled? do
    admin_groups() != []
  end

  @doc """
  Returns true when the scope belongs to a user in at least one configured admin group.
  """
  def admin?(%__MODULE__{user: %User{groups: groups}}) when is_list(groups) do
    case admin_groups() do
      [] -> false
      configured -> Enum.any?(groups, &(&1 in configured))
    end
  end

  def admin?(_), do: false

  @doc """
  Returns true when the scope is allowed to upload, edit, and delete books.

  When no admin groups are configured, all authenticated users are allowed.
  """
  def can_manage_library?(%__MODULE__{user: %User{}} = scope) do
    not admin_restrictions_enabled?() or admin?(scope)
  end

  def can_manage_library?(_), do: false

  @doc """
  Returns true when the scope is allowed to access the Oban dashboard.

  When no admin groups are configured, all authenticated users are allowed.
  """
  def can_access_oban?(%__MODULE__{} = scope), do: can_manage_library?(scope)
  def can_access_oban?(_), do: false
end

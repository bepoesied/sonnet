defmodule Sonnet.Repo.Migrations.AddGroupsToUsers do
  use Ecto.Migration

  def change do
    alter table(:users) do
      add :groups, {:array, :string}, null: false, default: []
    end
  end
end

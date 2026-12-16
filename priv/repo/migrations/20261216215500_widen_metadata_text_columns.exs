defmodule Sonnet.Repo.Migrations.WidenMetadataTextColumns do
  use Ecto.Migration

  def change do
    alter table(:books) do
      modify :title, :text, null: false, from: {:string, null: false}
      modify :subtitle, :text, from: :string
      modify :author, :text, from: :string
      modify :narrator, :text, from: :string
      modify :publisher, :text, from: :string
    end

    alter table(:collections) do
      modify :name, :text, null: false, from: {:string, null: false}
    end

    alter table(:collection_items) do
      modify :sequence, :text, from: :string
    end
  end
end

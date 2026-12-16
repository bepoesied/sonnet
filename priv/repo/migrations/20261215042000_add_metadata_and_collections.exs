defmodule Sonnet.Repo.Migrations.AddMetadataAndCollections do
  use Ecto.Migration

  def change do
    alter table(:books) do
      add :subtitle, :string
      add :published_year, :integer
      add :publisher, :string
      add :asin, :string
      add :isbn, :string
      add :language, :string
      add :genres, {:array, :string}, default: [], null: false
    end

    create index(:books, [:asin])
    create index(:books, [:isbn])

    create table(:collections) do
      add :name, :string, null: false
      add :description, :text
      add :cover_s3_key, :string

      timestamps(type: :utc_datetime)
    end

    create unique_index(:collections, ["lower(name)"], name: :collections_lower_name_index)

    create table(:collection_items) do
      add :collection_id, references(:collections, on_delete: :delete_all), null: false
      add :child_collection_id, references(:collections, on_delete: :delete_all)
      add :book_id, references(:books, on_delete: :delete_all)
      add :position, :integer, null: false, default: 0
      add :sequence, :string
      add :sort_order, :float

      timestamps(type: :utc_datetime)
    end

    create constraint(:collection_items, :collection_items_single_target,
             check:
               "(child_collection_id IS NOT NULL AND book_id IS NULL) OR (child_collection_id IS NULL AND book_id IS NOT NULL)"
           )

    create constraint(:collection_items, :collection_items_no_self_nesting,
             check: "child_collection_id IS NULL OR child_collection_id <> collection_id"
           )

    create unique_index(:collection_items, [:collection_id, :child_collection_id],
             where: "child_collection_id IS NOT NULL",
             name: :collection_items_collection_id_child_collection_id_index
           )

    create unique_index(:collection_items, [:collection_id, :book_id],
             where: "book_id IS NOT NULL",
             name: :collection_items_collection_id_book_id_index
           )

    create index(:collection_items, [:collection_id, :position])
    create index(:collection_items, [:child_collection_id])
    create index(:collection_items, [:book_id])
  end
end

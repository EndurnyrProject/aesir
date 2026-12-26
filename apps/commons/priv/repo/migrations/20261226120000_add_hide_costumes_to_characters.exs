defmodule Aesir.Repo.Migrations.AddHideCostumesToCharacters do
  use Ecto.Migration

  def change do
    alter table(:characters) do
      add :hide_costumes, :boolean, null: false, default: false
    end
  end
end

defmodule Aesir.Repo.Migrations.AddJobChangeLevelsToCharacters do
  use Ecto.Migration

  def change do
    alter table(:characters) do
      add :job_change_levels, :map, null: false, default: %{}
    end
  end
end

defmodule Aesir.Repo.Migrations.AddBossTombstones do
  use Ecto.Migration

  def change do
    alter table(:boss_respawns) do
      add :killed_at, :utc_datetime_usec
      add :tomb_x, :integer
      add :tomb_y, :integer
      add :tomb_dir, :integer
      add :tomb_mob, :string
      add :tomb_killer, :string
    end
  end
end

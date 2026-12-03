defmodule Aesir.Repo.Migrations.AddTaekwonMissionToCharacters do
  use Ecto.Migration

  def change do
    alter table(:characters) do
      add :taekwon_mission_mob_id, :integer, null: false, default: 0
      add :taekwon_mission_count, :integer, null: false, default: 0
    end
  end
end

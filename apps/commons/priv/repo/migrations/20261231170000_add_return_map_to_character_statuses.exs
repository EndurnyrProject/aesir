defmodule Aesir.Repo.Migrations.AddReturnMapToCharacterStatuses do
  use Ecto.Migration

  @spec change() :: term()
  def change do
    alter table(:character_statuses) do
      add :return_map, :string
    end
  end
end

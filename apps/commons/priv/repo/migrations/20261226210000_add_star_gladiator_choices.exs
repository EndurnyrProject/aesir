defmodule Aesir.Repo.Migrations.AddStarGladiatorChoices do
  use Ecto.Migration

  def change do
    alter table(:characters) do
      add :sg_feel_sun, :string
      add :sg_feel_moon, :string
      add :sg_feel_star, :string
      add :sg_hate_sun, :integer
      add :sg_hate_moon, :integer
      add :sg_hate_star, :integer
    end
  end
end

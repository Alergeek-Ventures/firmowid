defmodule Firmowid.Repo.Migrations.AddNewsEmails do
  @moduledoc """
  The monthly news email: its approvals, its deliveries and each account's choice to get it.
  """

  use Ecto.Migration

  def up do
    create table(:news_deliveries, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("uuid_generate_v7()"), primary_key: true
      add :issue, :text, null: false
      add :sent_at, :utc_datetime

      add :inserted_at, :utc_datetime,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :updated_at, :utc_datetime, null: false, default: fragment("(now() AT TIME ZONE 'utc')")

      add :user_id,
          references(:users,
            column: :id,
            name: "news_deliveries_user_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :delete_all
          ),
          null: false
    end

    create unique_index(:news_deliveries, [:issue, :user_id],
             name: "news_deliveries_unique_issue_per_user_index"
           )

    create index(:news_deliveries, [:user_id])

    alter table(:users) do
      add :news_emails_enabled, :boolean, null: false, default: true
    end

    # Whoever turned the guidance emails off wants no such emails from us.
    execute "UPDATE users SET news_emails_enabled = false WHERE NOT guidance_emails_enabled"

    create table(:news_approvals, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("uuid_generate_v7()"), primary_key: true
      add :issue, :text, null: false
      add :fingerprint, :text, null: false

      add :inserted_at, :utc_datetime,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :updated_at, :utc_datetime, null: false, default: fragment("(now() AT TIME ZONE 'utc')")

      add :approved_by_id,
          references(:users,
            column: :id,
            name: "news_approvals_approved_by_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :nilify_all
          )
    end

    create unique_index(:news_approvals, [:issue], name: "news_approvals_unique_issue_index")
  end

  def down do
    drop constraint(:news_approvals, "news_approvals_approved_by_id_fkey")

    drop_if_exists unique_index(:news_approvals, [:issue],
                     name: "news_approvals_unique_issue_index"
                   )

    drop table(:news_approvals)

    alter table(:users) do
      remove :news_emails_enabled
    end

    drop_if_exists index(:news_deliveries, [:user_id])

    drop constraint(:news_deliveries, "news_deliveries_user_id_fkey")

    drop_if_exists unique_index(:news_deliveries, [:issue, :user_id],
                     name: "news_deliveries_unique_issue_per_user_index"
                   )

    drop table(:news_deliveries)
  end
end

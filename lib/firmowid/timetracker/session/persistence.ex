defmodule Firmowid.Timetracker.Session.Persistence do
  @moduledoc "PostgreSQL configuration for time tracking sessions."
  use Spark.Dsl.Fragment, of: Ash.Resource, data_layer: AshPostgres.DataLayer

  postgres do
    table "sessions"
    repo Firmowid.Repo

    references do
      reference :member, on_delete: :delete
    end

    custom_indexes do
      index [:member_id]
    end

    custom_statements do
      # Legacy sessions stay outside the exclusion constraint. The migration of
      # 2026-10-23 repaired their overlaps, but could not rebuild the constraint
      # in its transaction, which still held the deleted reversed row version.
      statement :exclude_overlapping_member_sessions do
        up """
        ALTER TABLE sessions
        ADD CONSTRAINT no_overlapping_member_sessions
        EXCLUDE USING gist (
          member_id WITH =,
          tsrange(start_datetime, end_datetime, '[)') WITH &&
        )
        WHERE (inserted_at >= TIMESTAMP '2025-07-09 00:00:00');
        """

        down """
        ALTER TABLE sessions DROP CONSTRAINT no_overlapping_member_sessions;
        """
      end

      statement :normalize_session_boundaries_to_minutes do
        up """
        DO $$
        BEGIN
          ALTER TABLE sessions DISABLE TRIGGER no_session_overlap_trigger;

          UPDATE sessions
          SET
            start_datetime = date_trunc('minute', start_datetime),
            end_datetime = date_trunc('minute', end_datetime)
          WHERE
            start_datetime >= TIMESTAMPTZ '2026-08-01 00:00:00Z'
            AND start_datetime < TIMESTAMPTZ '2026-09-01 00:00:00Z'
            AND (
              start_datetime IS DISTINCT FROM date_trunc('minute', start_datetime)
              OR end_datetime IS DISTINCT FROM date_trunc('minute', end_datetime)
            );

          ALTER TABLE sessions ENABLE TRIGGER no_session_overlap_trigger;
        END $$;
        """

        down "SELECT 1;"
      end

      statement :prevent_member_session_overlap do
        up """
        CREATE OR REPLACE FUNCTION prevent_session_overlap()
        RETURNS TRIGGER AS $$
        DECLARE
          new_start timestamp := NEW.start_datetime;
          new_end timestamp := NEW.end_datetime;
        BEGIN
          IF EXISTS (
            SELECT 1 FROM sessions
            WHERE member_id = NEW.member_id
              AND id <> COALESCE(NEW.id, '00000000-0000-0000-0000-000000000000')
              AND (
                start_datetime < COALESCE(new_end, 'infinity') AND COALESCE(end_datetime, 'infinity') > new_start
              )
          ) THEN
            RAISE EXCEPTION 'Session for this member overlaps with an existing session.';
          END IF;
          RETURN NEW;
        END;
        $$ LANGUAGE plpgsql;
        """

        down """
        CREATE OR REPLACE FUNCTION prevent_session_overlap()
        RETURNS TRIGGER AS $$
        DECLARE
          new_start timestamp := NEW.start_datetime;
          new_end timestamp := NEW.end_datetime;
        BEGIN
          IF EXISTS (
            SELECT 1 FROM sessions
            WHERE user_id = NEW.user_id
              AND id <> COALESCE(NEW.id, '00000000-0000-0000-0000-000000000000')
              AND (
                start_datetime < COALESCE(new_end, 'infinity') AND COALESCE(end_datetime, 'infinity') > new_start
              )
          ) THEN
            RAISE EXCEPTION 'Session for this user overlaps with an existing session.';
          END IF;
          RETURN NEW;
        END;
        $$ LANGUAGE plpgsql;
        """
      end
    end
  end
end

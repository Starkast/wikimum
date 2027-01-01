# frozen_string_literal: true

Sequel.migration do
  up do
    alter_table(:users) do
      add_column :sessions_valid_after, :timestamptz
    end

    from(:users).update(sessions_valid_after: Sequel::CURRENT_TIMESTAMP)
  end

  down do
    alter_table(:users) do
      drop_column :sessions_valid_after
    end
  end
end

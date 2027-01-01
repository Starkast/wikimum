# frozen_string_literal: true

Sequel.migration do
  up do
    from(:bot_credentials).where(owner_starkast: false, revoked_on: nil).update(revoked_on: Sequel::CURRENT_TIMESTAMP)

    alter_table(:bot_credentials) do
      drop_column :owner_starkast
    end
  end

  down do
    alter_table(:bot_credentials) do
      add_column :owner_starkast, TrueClass, null: false, default: false
    end

    from(:bot_credentials).update(owner_starkast: true)
  end
end

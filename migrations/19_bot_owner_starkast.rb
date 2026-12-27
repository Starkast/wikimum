# frozen_string_literal: true

Sequel.migration do
  change do
    alter_table(:bot_credentials) do
      add_column :owner_starkast, TrueClass, null: false, default: false
    end
  end
end

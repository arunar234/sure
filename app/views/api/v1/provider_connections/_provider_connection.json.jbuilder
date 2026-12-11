# frozen_string_literal: true

json.extract! provider_connection,
              :id,
              :provider,
              :provider_type,
              :name,
              :status,
              :requires_update,
              :credentials_configured,
              :scheduled_for_deletion,
              :pending_account_setup,
              :institution,
              :accounts,
              :sync,
              :sync_schedule,
              :missing_data_products,
              :created_at,
              :updated_at

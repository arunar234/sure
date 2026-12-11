# frozen_string_literal: true

class Api::V1::ProviderConnectionsController < Api::V1::BaseController
  before_action :ensure_read_scope
  before_action -> { authorize_scope!(:write) }, only: %i[sync schedule]
  before_action :reject_guest_writes!, only: %i[sync schedule]
  before_action :set_item, only: %i[sync schedule]

  def index
    @provider_connections = ProviderConnectionStatus.for_family(current_resource_owner.family)
    render :index
  rescue StandardError => e
    Rails.logger.error "ProviderConnectionsController#index error: #{e.message}"
    e.backtrace&.each { |line| Rails.logger.error line }

    render_json({
      error: "internal_server_error",
      message: "An unexpected error occurred"
    }, status: :internal_server_error)
  end

  # POST /api/v1/provider_connections/:id/sync?provider_type=PlaidItem
  # Pulls this connection from the bank now, as the web Sync button does.
  def sync
    if @item.respond_to?(:sync_later_with_provider_refresh)
      @item.sync_later_with_provider_refresh
    else
      @item.sync_later
    end
    render_connection(status: :accepted)
  end

  # PATCH /api/v1/provider_connections/:id/schedule?provider_type=PlaidItem
  # { "interval_minutes": 15 } sets how often it syncs on its own; null leaves
  # it to the daily family sync.
  def schedule
    return render_json({ error: "bad_request", message: "interval_minutes is required" }, status: :bad_request) unless params.key?(:interval_minutes)

    interval = params[:interval_minutes].presence
    if interval.nil?
      @item.sync_schedule&.destroy!
    else
      schedule = SyncSchedule.assign(@item, interval.to_i)
      if schedule.errors.any?
        return render_json({ error: "validation_failed", message: schedule.errors.full_messages.to_sentence }, status: :unprocessable_entity)
      end
    end
    @item.reload
    render_connection
  end

  private
    # Looked up through the family's own association, so an unknown type or
    # another family's id is a 404.
    def set_item
      association = SyncSchedule.schedulable_associations[params[:provider_type].to_s]
      return render_json({ error: "not_found", message: "Connection not found" }, status: :not_found) unless association

      @item = current_resource_owner.family.public_send(association).find_by(id: params[:id])
      render_json({ error: "not_found", message: "Connection not found" }, status: :not_found) unless @item
    end

    def render_connection(status: :ok)
      connection = ProviderConnectionStatus.for_family(current_resource_owner.family).find { |c| c[:id] == @item.id && c[:provider_type] == @item.class.name }
      render json: connection, status: status
    end

    def ensure_read_scope
      authorize_scope!(:read)
    end
end

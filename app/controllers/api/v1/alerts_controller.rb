# frozen_string_literal: true

#   GET   /api/v1/alerts           latest alerts, how many are unread, and your settings
#   POST  /api/v1/alerts/read      mark all, or { ids: [] }, as read
#   PATCH /api/v1/alerts/settings  which kinds you want, and over/under what amount
class Api::V1::AlertsController < Api::V1::BaseController
  LIMIT = 100

  before_action -> { authorize_scope!(:read) }, only: :index
  before_action -> { authorize_scope!(:read_write) }, only: %i[read update_settings]

  def index
    alerts = family.alerts
    render json: {
      unread: alerts.unread.count,
      push_ready: Apns::Client.available?,
      push_registered: current_resource_owner.push_subscriptions.recent.exists?,
      settings: Alert::Settings.for(current_resource_owner).to_h,
      alerts: alerts.recent.limit(LIMIT).map { |alert| alert.slice(:id, :kind, :title, :body, :data, :read_at, :created_at) }
    }
  end

  def read
    scope = family.alerts.unread
    scope = scope.where(id: Array(params[:ids]).map(&:to_s)) if params.key?(:ids)
    scope.update_all(read_at: Time.current)
    head :no_content
  end

  def update_settings
    settings = Alert::Settings.for(current_resource_owner).update!(params.require(:settings).permit(*Alert::Settings::DEFAULTS.keys))
    render json: { settings: settings.to_h }
  end

  private
    def family
      current_resource_owner.family
    end
end

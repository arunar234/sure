# Plaid Link for the iPhone app. The app opens #show in an in-app browser with
# a PlaidLinkHandoff token in place of a web session; when Link finishes, the
# page hands control back to the app through the auditor-app:// scheme.
#
# OAuth banks send the browser to the redirect URI registered with Plaid
# (/accounts); a cookie set here routes that return to #oauth, which picks
# Link back up where it left off.
class MobilePlaidLinksController < ApplicationController
  RETURN_COOKIE = :mobile_plaid_link

  skip_authentication
  skip_before_action :set_default_chat, raise: false
  skip_forgery_protection only: %i[complete record_exit]
  layout false

  before_action :load_handoff, only: %i[show complete record_exit]

  def show
    @link_token = link_token
    cookies[RETURN_COOKIE] = { value: "1", expires: PlaidLinkHandoff::LIFETIME.from_now, httponly: true, same_site: :lax, secure: request.ssl? }
    render :link
  rescue Plaid::ApiError => e
    @error = friendly_error(e)
    render :link, status: :bad_gateway
  end

  def oauth
    @resume = true
    render :link
  end

  def complete
    if @handoff.update?
      @handoff.plaid_item.sync_later_with_provider_refresh
      return render json: { status: "ok", name: @handoff.plaid_item.name }
    end

    metadata = params.permit(metadata: {}).fetch(:metadata, {}).to_h
    institution = metadata["institution"] || {}
    name = institution["name"].presence || "Bank"

    if params[:confirm_duplicate] != "1" && (duplicates = duplicate_items(institution)).any?
      return render json: { status: "duplicate", names: duplicates.map(&:name) }
    end

    @handoff.family.create_plaid_item!(public_token: params.require(:public_token), item_name: name, region: "us",
                                       institution_id: institution["institution_id"].presence)
    cookies.delete(RETURN_COOKIE)
    render json: { status: "ok", name: name }
  rescue Plaid::ApiError => e
    render json: { status: "error", message: friendly_error(e) }, status: :bad_gateway
  end

  # Link closed with an error: keep Plaid's reason, so a bank that won't
  # connect can be looked up by its error code and Link session.
  def record_exit
    error = params.permit(error: {}).fetch(:error, {}).to_h
    metadata = params.permit(metadata: {}).fetch(:metadata, {}).to_h
    DebugLogEntry.capture(
      category: "provider_auth",
      level: "warn",
      message: "Plaid Link exited: #{error["error_code"].presence || metadata["status"].presence || "cancelled"}",
      source: "MobilePlaidLinksController#record_exit",
      provider_key: "plaid",
      family: @handoff.family,
      user: @handoff.user,
      metadata: {
        error_type: error["error_type"], error_code: error["error_code"], error_message: error["error_message"],
        display_message: error["display_message"], status: metadata["status"],
        institution: metadata.dig("institution", "name"), institution_id: metadata.dig("institution", "institution_id"),
        link_session_id: metadata["link_session_id"], request_id: metadata["request_id"]
      }.compact
    )
    head :no_content
  end

  private
    def load_handoff
      @handoff = PlaidLinkHandoff.find(params[:token])
      if @handoff.nil?
        @error = "This link has expired. Go back to the app and try again."
        return render(:link, status: :gone) if request.get?
        return render(json: { status: "error", message: @error }, status: :gone)
      end
      return deny unless @handoff.allowed?

      @token = params[:token]
      Current.session = @handoff.user.sessions.build(user_agent: request.user_agent, ip_address: request.ip)
    end

    def deny
      @error = "Ask a household admin to connect this bank."
      request.get? ? render(:link, status: :forbidden) : render(json: { status: "error", message: @error }, status: :forbidden)
    end

    def link_token
      if @handoff.update?
        @handoff.plaid_item.get_update_link_token(webhooks_url: plaid_us_webhooks_url, redirect_url: accounts_url,
                                                  account_selection_enabled: @handoff.add_accounts? && @handoff.plaid_item.us?)
      else
        @handoff.family.get_link_token(webhooks_url: plaid_us_webhooks_url, redirect_url: accounts_url,
                                       accountable_type: @handoff.accountable_type, region: :us)
      end
    end

    # Same address as PlaidItemsController#plaid_us_webhooks_url.
    def plaid_us_webhooks_url
      return webhooks_plaid_url if Rails.env.production?

      ENV.fetch("DEV_WEBHOOKS_URL", root_url.chomp("/")) + "/webhooks/plaid"
    end

    def duplicate_items(institution)
      scope = @handoff.family.plaid_items.active.where(plaid_region: "us")
      scope = scope.owned_by(@handoff.user) unless @handoff.user.admin?
      id = institution["institution_id"].presence
      name = institution["name"].to_s.strip.downcase.presence
      scope.select do |item|
        id && item.institution_id.present? ? item.institution_id == id : name && item.name.to_s.strip.downcase == name
      end
    end

    def friendly_error(error)
      body = JSON.parse(error.response_body.to_s) rescue {}
      body["display_message"].presence || body["error_message"].presence || "Plaid couldn't start. Try again in a minute."
    end
end

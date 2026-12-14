# frozen_string_literal: true

# POST /api/v1/plaid_link_sessions
#   { accountable_type: "CreditCard" }  connect a new bank
#   { plaid_item_id: "..." }            reconnect, or share more data with, a connection
#   { plaid_item_id: "...", add_accounts: true }  pick accounts opened since connecting
# Returns { url } for the app to open in an in-app browser (MobilePlaidLinksController).
class Api::V1::PlaidLinkSessionsController < Api::V1::BaseController
  before_action -> { authorize_scope!(:read_write) }
  before_action :reject_guest_writes!

  def create
    user = current_resource_owner
    item = params[:plaid_item_id].present? ? user.family.plaid_items.find(params[:plaid_item_id]) : nil
    handoff = PlaidLinkHandoff.new(user: user, accountable_type: params[:accountable_type], plaid_item: item)

    unless handoff.allowed?
      return render json: { error: "forbidden", message: "Ask a household admin to connect this bank." }, status: :forbidden
    end
    unless Provider::Registry.plaid_provider_for_region(:us)
      return render json: { error: "unavailable", message: "Plaid isn't set up on this server." }, status: :unprocessable_entity
    end

    add_accounts = ActiveModel::Type::Boolean.new.cast(params[:add_accounts]) == true
    token = PlaidLinkHandoff.issue(user: user, accountable_type: handoff.accountable_type, plaid_item: item, add_accounts: add_accounts)
    render json: { url: mobile_plaid_link_url(token: token), expires_in: PlaidLinkHandoff::LIFETIME.to_i }, status: :created
  end
end

# frozen_string_literal: true

class Api::V1::TransfersController < Api::V1::BaseController
  include Pagy::Backend
  include Api::V1::TransferDecisionFiltering

  before_action :ensure_read_scope
  before_action -> { authorize_scope!(:write) }, only: %i[confirm reject]
  before_action :reject_guest_writes!, only: %i[confirm reject]
  before_action :set_transfer, only: %i[show confirm reject]
  before_action :require_both_accounts_writable, only: %i[confirm reject]

  def index
    transfers_query = apply_transfer_decision_filters(transfers_scope, status_model: Transfer).order(created_at: :desc)
    @per_page = safe_per_page_param

    @pagy, @transfers = pagy(
      transfers_query,
      page: safe_page_param,
      limit: @per_page
    )

    render :index
  rescue Api::V1::TransferDecisionFiltering::InvalidFilterError => e
    render_validation_error(e.message)
  end

  def show
    render :show
  end

  # POST /api/v1/transfers/:id/confirm — accept an auto-matched pair: both
  # legs become a transfer and leave spending and income.
  def confirm
    @transfer.confirm!
    render :show
  end

  # POST /api/v1/transfers/:id/reject — not a transfer; the pair is not
  # suggested again.
  def reject
    @transfer.reject!
    head :no_content
  end

  private

    def set_transfer
      raise ActiveRecord::RecordNotFound unless valid_uuid?(params[:id])

      @transfer = transfers_scope.find(params[:id])
    end

    # Confirming or rejecting rewrites both transactions, as on the web.
    def require_both_accounts_writable
      accounts = [ @transfer.outflow_transaction.entry.account, @transfer.inflow_transaction.entry.account ]
      return if accounts.all? { |a| a.permission_for(current_resource_owner).in?([ :owner, :full_control, :read_write ]) }

      render_json({ error: "forbidden", message: "You can't change these accounts" }, status: :forbidden)
    end

    def transfers_scope
      transfer_decision_scope(Transfer)
    end
end

# frozen_string_literal: true

#   GET    /api/v1/categorization  uncategorized transactions, grouped by who they are with
#   POST   /api/v1/categorization  { transaction_ids, category_id, remember, name, type } sort them; remember also makes a rule
#                                  { moved: true } in place of category_id: money between your own accounts
#   DELETE /api/v1/categorization  { transaction_ids, rule_id } take that back
class Api::V1::CategorizationsController < Api::V1::BaseController
  before_action -> { authorize_scope!(:read) }, only: :show
  before_action -> { authorize_scope!(:read_write) }, except: :show
  before_action :reject_guest_writes!, except: :show

  def show
    render json: {
      remaining: categorize.remaining,
      frequent_category_ids: categorize.frequent_categories,
      groups: categorize.groups.map { |group| group_json(group) }
    }
  end

  def create
    category = family.categories.find_by(id: params[:category_id])
    return render_validation_error("Pick one of your categories") unless category || ActiveModel::Type::Boolean.new.cast(params[:moved])

    result = categorize.apply!(
      transaction_ids: params[:transaction_ids], category: category,
      remember: ActiveModel::Type::Boolean.new.cast(params[:remember]),
      name: params[:name], type: params[:type].presence_in(%w[income expense])
    )
    render json: { updated: result.updated, rule_id: result.rule&.id }, status: :created
  end

  def destroy
    render json: { updated: categorize.undo!(transaction_ids: params[:transaction_ids], rule_id: params[:rule_id]) }
  end

  private
    def family
      current_resource_owner.family
    end

    def categorize
      @categorize ||= Transaction::QuickCategorize.new(family, Current.annotatable_entries)
    end

    def group_json(group)
      entries = group.entries
      {
        name: group.display_name, type: group.transaction_type, logo_url: group.merchant.try(:logo_url).presence,
        count: entries.size, currency: entries.first.currency, total: entries.sum { |entry| entry.amount.abs }.to_f,
        transaction_ids: entries.map(&:entryable_id),
        latest: entries.first(Transaction::QuickCategorize::SAMPLES).map { |entry| { date: entry.date, name: entry.name, amount: -entry.amount.to_f, account: entry.account.name } }
      }
    end
end

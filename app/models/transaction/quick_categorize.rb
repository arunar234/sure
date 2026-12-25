# Sorting uncategorized transactions a group at a time: everything from one
# merchant gets a category in one go and, if asked, a rule for the ones to come.
# Money that only moved between the family's own accounts can be marked as that
# instead, which keeps it out of budgets and reports.
class Transaction::QuickCategorize
  GROUPS = 60
  SAMPLES = 4

  Result = Data.define(:updated, :rule)

  # @param entries [ActiveRecord::Relation] the entries the caller may change
  def initialize(family, entries)
    @family = family
    @entries = entries
  end

  def remaining
    entries.uncategorized_transactions.count
  end

  def groups
    Transaction::Grouper.strategy.call(entries.preload(:account), limit: GROUPS)
  end

  # What this family reaches for most, to offer first.
  def frequent_categories(limit: 8)
    family.transactions.joins(:entry).where(entries: { date: 1.year.ago.to_date.. }).where.not(category_id: nil)
          .group(:category_id).order(Arel.sql("COUNT(*) DESC")).limit(limit).count.keys
  end

  # @param category [Category, nil] nil marks them as moved money
  def apply!(transaction_ids:, category:, remember: false, name: nil, type: nil)
    rule = nil
    updated = Transaction.transaction do
      chosen = chosen_entries(transaction_ids).uncategorized_transactions
      merchant = chosen.first&.entryable&.merchant if remember
      count = category ? chosen.bulk_update!({ category_id: category.id }) : mark_moved!(chosen)
      rule = create_rule!(category, merchant: merchant, name: name, type: type) if remember && count.positive?
      count
    end
    Result.new(updated: updated, rule: rule)
  end

  # Puts them back as they were, free for rules to sort again.
  def undo!(transaction_ids:, rule_id: nil)
    Transaction.transaction do
      family.rules.find_by(id: rule_id)&.destroy! if rule_id.present?
      chosen_entries(transaction_ids).includes(:entryable).each do |entry|
        entry.entryable.update!(category_id: nil, kind: entry.entryable.funds_movement? && !entry.entryable.transfer ? "standard" : entry.entryable.kind, locked_attributes: entry.entryable.locked_attributes.except("category_id"))
        entry.update!(user_modified: false) if entry.locked_attributes.blank? && entry.entryable.locked_attributes.blank?
      end.size
    end
  end

  private
    attr_reader :family, :entries

    def chosen_entries(transaction_ids)
      entries.excluding_split_parents.where(entryable_type: "Transaction", entryable_id: Array(transaction_ids).map(&:to_s))
    end

    def mark_moved!(chosen)
      chosen.includes(:entryable).to_a.each { |entry| entry.entryable.update!(kind: "funds_movement") }.size
    end

    # By merchant when there is one: the bank's own wording rarely contains the
    # merchant's name, so a rule on the name would match nothing.
    def create_rule!(category, merchant:, name:, type:)
      return if merchant.nil? && name.blank?

      family.rules.build(name: merchant&.name || name, resource_type: "transaction", active: true).tap do |rule|
        if merchant
          rule.conditions.build(condition_type: "transaction_merchant", operator: "=", value: merchant.id)
        else
          rule.conditions.build(condition_type: "transaction_name", operator: "like", value: name)
        end
        rule.conditions.build(condition_type: "transaction_type", operator: "=", value: type) if type.present?
        if category
          rule.actions.build(action_type: "set_transaction_category", value: category.id.to_s)
        else
          rule.actions.build(action_type: "exclude_transaction")
        end
        rule.save!
      end
    end
end

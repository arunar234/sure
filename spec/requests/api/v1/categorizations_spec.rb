# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'API V1 Categorization', type: :request do
  let(:family) { Family.create!(name: 'API Family', currency: 'USD', locale: 'en', date_format: '%m-%d-%Y') }
  let(:user) { family.users.create!(email: 'api-user@example.com', password: 'password123', password_confirmation: 'password123') }
  let(:api_key) do
    key = ApiKey.generate_secure_key
    ApiKey.create!(
      user: user,
      name: 'API Docs Key',
      key: key,
      scopes: %w[read_write],
      source: 'web'
    )
  end
  let(:'X-Api-Key') { api_key.plain_key }
  let(:account) { family.accounts.create!(name: 'Card', owner: user, balance: 0, currency: 'USD', accountable: CreditCard.new) }
  let(:category) { family.categories.create!(name: 'Groceries', color: '#30a46c') }
  let(:transaction) { account.entries.create!(name: 'Corner Shop', date: Date.current, amount: 20, currency: 'USD', entryable: Transaction.new).entryable }

  path '/api/v1/categorization' do
    get 'List uncategorized transactions in groups' do
      tags 'Transactions'
      description 'Transactions without a category, grouped by who they are with, and the categories this family uses most.'
      security [ { apiKeyAuth: [] } ]
      produces 'application/json'

      response '200', 'groups returned' do
        schema '$ref' => '#/components/schemas/CategorizationQueue'
        before { transaction }
        run_test!
      end

      response '401', 'unauthorized' do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:'X-Api-Key') { 'invalid-key' }
        run_test!
      end
    end

    post 'Sort a group of transactions' do
      tags 'Transactions'
      description 'Gives the transactions a category or, with moved, marks them as money that only moved between the family\'s own accounts. remember also makes a rule for the ones to come.'
      security [ { apiKeyAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'
      parameter name: :body, in: :body, required: true, schema: {
        type: :object,
        required: %w[transaction_ids],
        properties: {
          transaction_ids: { type: :array, items: { type: :string, format: :uuid } },
          category_id: { type: :string, format: :uuid, description: 'Required unless moved is true' },
          moved: { type: :boolean },
          remember: { type: :boolean },
          name: { type: :string, description: 'What the rule matches when the transactions have no merchant' },
          type: { type: :string, enum: %w[income expense] }
        }
      }

      response '201', 'transactions sorted' do
        schema type: :object, required: %w[updated rule_id], properties: { updated: { type: :integer }, rule_id: { type: :string, format: :uuid, nullable: true } }
        let(:body) { { transaction_ids: [ transaction.id ], category_id: category.id, remember: true, name: 'Corner Shop', type: 'expense' } }
        run_test!
      end

      response '422', 'no such category' do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:body) { { transaction_ids: [ transaction.id ] } }
        run_test!
      end
    end

    delete 'Take a sort back' do
      tags 'Transactions'
      description 'Leaves the transactions without a category again and deletes the rule made with them.'
      security [ { apiKeyAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'
      parameter name: :body, in: :body, required: true, schema: {
        type: :object,
        required: %w[transaction_ids],
        properties: { transaction_ids: { type: :array, items: { type: :string, format: :uuid } }, rule_id: { type: :string, format: :uuid } }
      }

      response '200', 'transactions put back' do
        schema type: :object, required: %w[updated], properties: { updated: { type: :integer } }
        let(:body) { { transaction_ids: [ transaction.id ] } }
        run_test!
      end
    end
  end
end

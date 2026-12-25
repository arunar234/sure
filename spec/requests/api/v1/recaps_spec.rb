# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'API V1 Recaps', type: :request do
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

  path '/api/v1/recaps/{month}' do
    parameter name: :month, in: :path, required: true, schema: { type: :string, pattern: '^\\d{4}-\\d{2}$' }, description: 'YYYY-MM, up to the current month'

    get 'Show a month as a short story' do
      tags 'Reports'
      description 'What came in and went out, where it went, the biggest purchases, the place visited most and what net worth did. Totals match the cash flow and spending reports.'
      security [ { apiKeyAuth: [] } ]
      produces 'application/json'

      let(:month) { Date.current.strftime('%Y-%m') }

      response '200', 'recap returned' do
        schema '$ref' => '#/components/schemas/MonthlyRecap'
        run_test!
      end

      response '422', 'not a month that has begun' do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:month) { 'nonsense' }
        run_test!
      end

      response '401', 'unauthorized' do
        schema '$ref' => '#/components/schemas/ErrorResponse'
        let(:'X-Api-Key') { 'invalid-key' }
        run_test!
      end
    end
  end
end

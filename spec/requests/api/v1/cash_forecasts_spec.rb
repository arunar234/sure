# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'API V1 Cash Forecast', type: :request do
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

  path '/api/v1/cash_forecast' do
    get 'Show cash today and what is due in and out of it' do
      tags 'Reports'
      description 'The balance of the cash accounts and the dated money ahead: card bills, tracked bills and deposits or payments that have been repeating. Everyday spending is not included.'
      parameter name: :days, in: :query, required: false, schema: { type: :integer, minimum: 7, maximum: 90, default: 45 }, description: 'How far ahead to look; brought within limits when outside them.'
      security [ { apiKeyAuth: [] } ]
      produces 'application/json'

      response '200', 'forecast returned' do
        schema '$ref' => '#/components/schemas/CashForecast'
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

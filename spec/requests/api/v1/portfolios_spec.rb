# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'API V1 Portfolio', type: :request do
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

  path '/api/v1/portfolio' do
    get 'Show every investment as one portfolio' do
      tags 'Investments'
      description 'Current holdings added up across the accounts the user counts in their finances, with gain against cost and the change today.'
      security [ { apiKeyAuth: [] } ]
      produces 'application/json'

      response '200', 'portfolio returned' do
        schema '$ref' => '#/components/schemas/Portfolio'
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

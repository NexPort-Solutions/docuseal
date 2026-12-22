# frozen_string_literal: true

RSpec.describe 'MCP token settings' do
  let(:account) { create(:account) }
  let(:user) { create(:user, account:) }
  let(:global_setting) { GlobalConfig.create!(key: GlobalConfig::ENABLE_MCP_KEY, value: true) }

  def initialize_mcp(token)
    post '/mcp', params: { jsonrpc: '2.0', id: 1, method: 'initialize' },
                 headers: { 'Authorization' => "Bearer #{token}" }, as: :json
  end

  it 'lists only the signed-in user tokens and masks their credentials' do
    # Arrange
    global_setting
    token = user.mcp_tokens.create!(name: 'Own connection')
    create(:user, account:).mcp_tokens.create!(name: 'Other connection')
    sign_in(user)

    # Initial Assert
    expect(user.mcp_tokens.active).to contain_exactly(token)

    # Act
    get settings_mcp_index_path

    # Assert
    expect(response).to have_http_status(:ok)
    expect(response.body).to include('Own connection', token.token_prefix)
    expect(response.body).not_to include('Other connection', token.token)
  end

  it 'issues a token to an authorized contributor and displays it only in the creation response' do
    # Arrange
    global_setting
    user.account_access_for(account).update!(role: AccountAccess::CONTRIBUTOR_ROLE)
    sign_in(user)

    # Initial Assert
    expect(user.mcp_tokens.active).to be_empty

    # Act
    post settings_mcp_index_path, params: { mcp_token: { name: 'ChatGPT validation' } }

    # Assert
    expect(response).to have_http_status(:created)
    expect(response.headers['Cache-Control']).to include('no-store')
    issued_value = Nokogiri::HTML(response.body).at_css('#mcp_token')['value']
    issued = user.mcp_tokens.active.sole
    expect(issued.name).to eq('ChatGPT validation')
    expect(issued.sha256).to eq(Digest::SHA256.hexdigest(issued_value))
  end

  it 'authenticates the owner and returns templates from only the default portal' do
    # Arrange
    global_setting
    user.account_access_for(account).update!(role: AccountAccess::CONTRIBUTOR_ROLE)
    own = create(:template, account:, author: user, name: 'Synthetic lookup DG')
    other_account = create(:account)
    other = create(:template, account: other_account, author: create(:user, account: other_account),
                              name: 'Synthetic lookup AST')
    create(:content_access, user:, securable: own, template_permission: ContentAccess::VIEWER_PERMISSION)
    hidden = create(:template, account:, author: create(:user, account:))
    create(:content_access, user:, securable: hidden, template_permission: ContentAccess::NO_ACCESS_PERMISSION)
    token = user.mcp_tokens.create!(name: 'ChatGPT validation')

    # Initial Assert
    expect(user.can_access_account?(other_account)).to be(false)
    expect(account.templates).to include(own)

    # Act
    post '/mcp', params: {
      jsonrpc: '2.0', id: 2, method: 'tools/call',
      params: { name: 'search_templates', arguments: { q: '' } }
    }, headers: { 'Authorization' => "Bearer #{token.token}" }, as: :json

    # Assert
    expect(response).to have_http_status(:ok)
    result = JSON.parse(response.parsed_body.dig('result', 'content', 0, 'text'))
    expect(result.pluck('id')).to contain_exactly(own.id)
    expect(result.pluck('id')).not_to include(other.id, hidden.id)
  end

  it 'revokes only the selected token and rejects further authentication with it' do
    # Arrange
    global_setting
    token = user.mcp_tokens.create!(name: 'Revoke this connection')
    untouched = user.mcp_tokens.create!(name: 'Keep this connection')
    sign_in(user)
    initialize_mcp(token.token)

    # Initial Assert
    expect(response).to have_http_status(:ok)
    expect(user.mcp_tokens.active).to contain_exactly(token, untouched)

    # Act
    delete settings_mcp_path(token)

    # Assert
    expect(response).to have_http_status(:see_other)
    expect(user.mcp_tokens.active).to contain_exactly(untouched)
    initialize_mcp(token.token)
    expect(response).to have_http_status(:unauthorized)
  end

  it 'does not permit a platform admin to revoke another user token from personal settings' do
    # Arrange
    global_setting
    admin = create(:user, account:, role: User::PLATFORM_ADMIN_ROLE)
    token = user.mcp_tokens.create!(name: 'Another owner')
    sign_in(admin)

    # Initial Assert
    expect(token.user).not_to eq(admin)
    expect(token.archived_at).to be_nil

    # Act
    expect { delete settings_mcp_path(token) }.to raise_error(ActiveRecord::RecordNotFound)

    # Assert
    expect(token.reload.archived_at).to be_nil
  end

  it 'blocks issuance when MCP is disabled' do
    # Arrange
    global_setting.update!(value: false)
    sign_in(user)

    # Initial Assert
    expect(McpToken.enabled?).to be(false)
    expect(user.mcp_tokens.active).to be_empty

    # Act
    post settings_mcp_index_path, params: { mcp_token: { name: 'Blocked token' } }

    # Assert
    expect(response).to redirect_to(settings_mcp_index_path)
    expect(user.mcp_tokens.active).to be_empty
  end
end

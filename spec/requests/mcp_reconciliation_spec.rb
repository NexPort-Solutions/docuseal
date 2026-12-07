# frozen_string_literal: true

RSpec.describe 'MCP template compatibility' do
  let(:account) { create(:account) }
  let(:user) { create(:user, account:) }
  let(:folder) { account.default_template_folder }
  let(:token) { user.mcp_tokens.create!(name: 'Test token') }
  let(:headers) { { 'Authorization' => "Bearer #{token.token}" } }

  before do
    GlobalConfig.create!(key: GlobalConfig::ENABLE_MCP_KEY, value: true)
  end

  def call_tool(name, arguments)
    post '/mcp', params: { jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name:, arguments: } },
                 headers:, as: :json
  end

  it 'preserves base64 PDF uploads for a contributor with permission on the default folder' do
    user.account_access_for(account).update!(role: AccountAccess::CONTRIBUTOR_ROLE)
    create(:content_access, user:, securable: folder, template_permission: ContentAccess::ADMIN_PERMISSION)
    pdf = Base64.strict_encode64(Rails.root.join('spec/fixtures/sample-document.pdf').binread)

    expect(account.templates).to be_empty
    expect(ContentPermissions::Resolver.new(user, account:).can_create_template_in_folder?(folder)).to be(true)

    call_tool('create_template', { file: pdf, filename: 'mcp-fixture.pdf' })

    expect(response).to have_http_status(:ok)
    result = JSON.parse(response.parsed_body.dig('result', 'content', 0, 'text'))
    template = account.templates.find(result.fetch('id'))
    expect(template.name).to eq('mcp-fixture')
    expect(template.documents.first.filename.to_s).to eq('mcp-fixture.pdf')
  end

  it 'denies template creation for a viewer with read access on the default folder' do
    user.account_access_for(account).update!(role: AccountAccess::VIEWER_ROLE)
    create(:content_access, user:, securable: folder, template_permission: ContentAccess::VIEWER_PERMISSION)

    expect(account.templates).to be_empty
    expect(ContentPermissions::Resolver.new(user, account:).can_create_template_in_folder?(folder)).to be(false)

    call_tool('create_template', { name: 'Viewer fixture' })

    expect(response).to have_http_status(:forbidden)
    expect(account.templates).to be_empty
  end
end

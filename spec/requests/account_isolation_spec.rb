# frozen_string_literal: true

RSpec.describe 'Account isolation' do
  let(:primary_account) { create(:account, name: 'Northwind') }
  let(:secondary_account) { create(:account, name: 'Contoso') }
  let(:outsider_account) { create(:account, name: 'Fabrikam') }
  let(:user) { create(:user, account: primary_account, email: 'operator@example.com') }

  before do
    user.account_accesses.find_or_create_by!(account: secondary_account) do |membership|
      membership.role = AccountAccess::ACCOUNT_ADMIN_ROLE
    end

    primary_folder = create(:template_folder, account: primary_account, author: user, name: 'Northwind Folder')
    secondary_folder = create(:template_folder, account: secondary_account, author: user, name: 'Contoso Folder')
    primary_template = create(:template, account: primary_account, author: user,
                                         folder: primary_folder, name: 'Northwind NDA')
    secondary_template = create(:template, account: secondary_account, author: user,
                                           folder: secondary_folder, name: 'Contoso MSA')
    create(:template, account: primary_account, author: user, name: 'Northwind Root Template')
    create(:template, account: secondary_account, author: user, name: 'Contoso Root Template')
    create(:submission, template: primary_template, created_by_user: user, name: 'Northwind Submission')
    create(:submission, template: secondary_template, created_by_user: user, name: 'Contoso Submission')
    create(:user, account: primary_account, email: 'primary.member@example.com', first_name: 'Primary',
                  last_name: 'Member')
    create(:user, account: secondary_account, email: 'secondary.member@example.com', first_name: 'Secondary',
                  last_name: 'Member')

    create(:account_config, account: primary_account, key: AccountConfig::BRANDING_SETTINGS_KEY,
                            value: {
                              'display_name' => 'Northwind Docs',
                              'support_email' => 'northwind-support@example.com'
                            })
    create(:account_config, account: secondary_account, key: AccountConfig::BRANDING_SETTINGS_KEY,
                            value: {
                              'display_name' => 'Contoso Docs',
                              'support_email' => 'contoso-support@example.com'
                            })
  end

  describe 'GET /templates' do
    it 'shows the dashboard toggle and omits creation controls for a Viewer' do
      # Arrange
      viewer = create(:user, account: primary_account)
      viewer.account_access_for(primary_account).update!(role: AccountAccess::VIEWER_ROLE)
      template = primary_account.templates.find_by!(name: 'Northwind Root Template')
      create(:content_access, user: viewer, securable: template, template_permission: ContentAccess::VIEWER_PERMISSION)
      sign_in(viewer)

      # Initial Assert
      resolver = ContentPermissions::Resolver.new(viewer, account: primary_account)
      expect(resolver.can_view_template?(template)).to be(true)
      expect(resolver.can_create_template_in_folder?(primary_account.default_template_folder)).to be(false)

      # Act
      get templates_path, params: { tour: 'true' }

      # Assert
      expect(response).to have_http_status(:ok)
      dashboard = Nokogiri::HTML(response.body)
      view_toggle = dashboard.at_css('#templates_submissions_toggle')
      expect(view_toggle.at_css('button[aria-pressed="true"]')['aria-label']).to eq('Templates')
      expect(view_toggle.at_css('button[aria-pressed="false"]')['aria-label']).to eq('Submissions')
      expect(dashboard.at_css('[data-target="dashboard-dropzone.fileDropzone"]')).to be_nil
      expect(dashboard.css('#file_dropzone_input, #app_tour')).to be_empty
    end

    it 'shows only the selected account templates and folders' do
      # Arrange
      sign_in(user)

      # Initial Assert
      expect(user.reload.account).to eq(primary_account)

      # Act
      get templates_path

      # Assert
      expect(response).to have_http_status(:ok)
      expect(response.body).to include('Northwind Folder')
      expect(response.body).to include('Northwind Root Template')
      expect(response.body).not_to include('Contoso Folder')
      expect(response.body).not_to include('Contoso Root Template')

      post select_account_path(secondary_account), params: { redirect_to: templates_path }
      follow_redirect!

      expect(user.reload.account).to eq(secondary_account)
      expect(response.body).to include('Contoso Folder')
      expect(response.body).to include('Contoso Root Template')
      expect(response.body).not_to include('Northwind Folder')
      expect(response.body).not_to include('Northwind Root Template')
    end
  end

  describe 'GET /submissions' do
    it 'shows only the selected account submissions' do
      # Arrange
      sign_in(user)

      # Initial Assert
      expect(user.reload.account).to eq(primary_account)

      # Act
      get submissions_path

      # Assert
      expect(response).to have_http_status(:ok)
      expect(response.body).to include('Northwind Submission')
      expect(response.body).not_to include('Contoso Submission')

      post select_account_path(secondary_account), params: { redirect_to: submissions_path }
      follow_redirect!

      expect(user.reload.account).to eq(secondary_account)
      expect(response.body).to include('Contoso Submission')
      expect(response.body).not_to include('Northwind Submission')
    end
  end

  describe 'GET /settings/users' do
    it 'shows only members of the selected account' do
      # Arrange
      sign_in(user)

      # Initial Assert
      expect(user.reload.account_admin_for?(primary_account)).to be(true)
      expect(user.account_admin_for?(secondary_account)).to be(true)

      # Act
      get settings_users_path

      # Assert
      expect(response).to have_http_status(:ok)
      expect(response.body).to include('primary.member@example.com')
      expect(response.body).not_to include('secondary.member@example.com')

      post select_account_path(secondary_account), params: { redirect_to: settings_users_path }
      follow_redirect!

      expect(response.body).to include('secondary.member@example.com')
      expect(response.body).not_to include('primary.member@example.com')
    end
  end

  describe 'GET /settings/account' do
    it 'shows branding values for the selected account only' do
      # Arrange
      sign_in(user)

      # Initial Assert
      expect(primary_account.branding_settings['display_name']).to eq('Northwind Docs')
      expect(secondary_account.branding_settings['display_name']).to eq('Contoso Docs')

      # Act
      get settings_account_path

      # Assert
      document = Nokogiri::HTML(response.body)

      expect(response).to have_http_status(:ok)
      expect(document.at_css("input[name='branding[display_name]']")&.[]('value')).to eq('Northwind Docs')
      support_email = document.at_css("input[name='branding[support_email]']")
      expect(support_email&.[]('value')).to eq('northwind-support@example.com')

      post select_account_path(secondary_account), params: { redirect_to: settings_account_path }
      follow_redirect!

      document = Nokogiri::HTML(response.body)

      expect(document.at_css("input[name='branding[display_name]']")&.[]('value')).to eq('Contoso Docs')
      expect(document.at_css("input[name='branding[support_email]']")&.[]('value')).to eq('contoso-support@example.com')
    end
  end

  describe 'POST /accounts/:account_id/select' do
    it 'rejects switching into an inaccessible account' do
      # Arrange
      sign_in(user)

      # Initial Assert
      expect(user.reload.account).to eq(primary_account)
      expect(user.can_access_account?(outsider_account)).to be(false)

      # Act / Assert
      expect do
        post select_account_path(outsider_account), params: { redirect_to: templates_path }
      end.to raise_error(ActiveRecord::RecordNotFound)

      expect(user.reload.account).to eq(primary_account)
    end
  end
end

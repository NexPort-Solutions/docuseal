# frozen_string_literal: true

describe 'Templates API' do
  let(:account) { create(:account, :with_testing_account) }
  let(:testing_account) { account.testing_accounts.first }
  let(:author) { create(:user, account:) }
  let(:testing_author) { create(:user, account: testing_account) }
  let(:folder) { create(:template_folder, account:) }
  let(:template_preferences) { { 'request_email_subject' => 'Subject text', 'request_email_body' => 'Body Text' } }

  before do
    allow(Accounts).to receive(:link_expires_at).and_return(Accounts::LINK_EXPIRES_AT)
  end

  describe 'GET /api/templates' do
    it 'returns a list of templates' do
      templates = [
        create(:template, account:,
                          author:,
                          folder:,
                          external_id: SecureRandom.base58(10),
                          preferences: template_preferences),
        create(:template, account:,
                          author:,
                          folder:,
                          external_id: SecureRandom.base58(10),
                          preferences: template_preferences)
      ].reverse

      get '/api/templates', headers: { 'x-auth-token': author.access_token.token }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['pagination']).to eq(JSON.parse({
        count: templates.size,
        next: templates.last.id,
        prev: templates.first.id
      }.to_json))
      expect(response.parsed_body['data']).to eq(JSON.parse(templates.map { |t| template_body(t) }.to_json))
    end
  end

  describe 'GET /api/templates/:id' do
    it 'returns a template' do
      template = create(:template, account:,
                                   author:,
                                   folder:,
                                   external_id: SecureRandom.base58(10),
                                   preferences: template_preferences)

      get "/api/templates/#{template.id}", headers: { 'x-auth-token': author.access_token.token }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq(JSON.parse(template_body(template).to_json))
    end

    it 'returns an authorization error if test account API token is used with a production template' do
      template = create(:template, account:,
                                   author:,
                                   folder:,
                                   external_id: SecureRandom.base58(10),
                                   preferences: template_preferences)

      get "/api/templates/#{template.id}", headers: { 'x-auth-token': testing_author.access_token.token }

      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body).to eq(
        JSON.parse({ error: "Template #{template.id} not found using testing API key; " \
                            'Use production API key to access production templates.' }.to_json)
      )
    end

    it 'returns an authorization error if production account API token is used with a test template' do
      template = create(:template, account: testing_account,
                                   author: testing_author,
                                   folder:,
                                   external_id: SecureRandom.base58(10),
                                   preferences: template_preferences)

      get "/api/templates/#{template.id}", headers: { 'x-auth-token': author.access_token.token }

      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body).to eq(
        JSON.parse({ error: "Template #{template.id} not found using production API key; " \
                            'Use testing API key to access testing templates.' }.to_json)
      )
    end
  end

  describe 'PUT /api/templates' do
    let(:template) do
      create(:template, account:,
                        author:,
                        folder:,
                        external_id: SecureRandom.base58(10),
                        preferences: template_preferences)
    end

    it 'updates a template' do
      put "/api/templates/#{template.id}", headers: { 'x-auth-token': author.access_token.token }, params: {
        name: 'Updated Template Name',
        external_id: '123456'
      }.to_json

      expect(response).to have_http_status(:ok)

      template.reload

      expect(template.name).to eq('Updated Template Name')
      expect(template.external_id).to eq('123456')
      expect(response.parsed_body).to eq(JSON.parse({
        id: template.id,
        updated_at: template.updated_at
      }.to_json))
    end

    it "enables the template's shared link" do
      expect do
        put "/api/templates/#{template.id}", headers: { 'x-auth-token': author.access_token.token }, params: {
          shared_link: true
        }.to_json
      end.to change { template.reload.shared_link }.from(false).to(true)
    end

    it "disables the template's shared link" do
      template.update(shared_link: true)

      expect do
        put "/api/templates/#{template.id}", headers: { 'x-auth-token': author.access_token.token }, params: {
          shared_link: false
        }.to_json
      end.to change { template.reload.shared_link }.from(true).to(false)
    end

    it 'enqueues an archive event when archiving an active template' do
      # Arrange
      webhook = create(:webhook_url, account:, events: ['template.archived'])

      # Initial Assert
      expect(template).not_to be_archived_at
      expect(SendTemplateArchivedWebhookRequestJob.jobs).to be_empty

      # Act
      put "/api/templates/#{template.id}",
          headers: { 'x-auth-token': author.access_token.token },
          params: { archived: true }.to_json

      # Assert
      expect(response).to have_http_status(:ok)
      expect(template.reload).to be_archived_at
      expect(SendTemplateArchivedWebhookRequestJob.jobs.map { |job| job['args'].first })
        .to contain_exactly(a_hash_including('template_id' => template.id, 'webhook_url_id' => webhook.id))
    end

    it 'keeps the original archive timestamp and skips the archive event on a repeat update' do
      # Arrange
      archived_at = 1.day.ago.change(usec: 0)
      template.update!(archived_at:)
      create(:webhook_url, account:, events: ['template.archived', 'template.updated'])

      # Initial Assert
      expect(template.reload.archived_at).to eq(archived_at)
      expect(SendTemplateArchivedWebhookRequestJob.jobs).to be_empty

      # Act
      put "/api/templates/#{template.id}",
          headers: { 'x-auth-token': author.access_token.token },
          params: { archived: true, name: 'Already archived' }.to_json

      # Assert
      expect(response).to have_http_status(:ok)
      expect(template.reload.archived_at).to eq(archived_at)
      expect(template.name).to eq('Already archived')
      expect(SendTemplateArchivedWebhookRequestJob.jobs).to be_empty
      expect(SendTemplateUpdatedWebhookRequestJob.jobs.size).to eq(1)
    end
  end

  describe 'DELETE /api/templates/:id' do
    it 'archives a template' do
      template = create(:template, account:,
                                   author:,
                                   folder:,
                                   external_id: SecureRandom.base58(10),
                                   preferences: template_preferences)

      delete "/api/templates/#{template.id}", headers: { 'x-auth-token': author.access_token.token }

      expect(response).to have_http_status(:ok)

      template.reload

      expect(template.archived_at).not_to be_nil
      expect(response.parsed_body).to eq(JSON.parse({
        id: template.id,
        archived_at: template.archived_at
      }.to_json))
    end

    it 'skips the archive event when soft-deleting an archived template' do
      # Arrange
      archived_at = 1.day.ago.change(usec: 0)
      template = create(:template, account:, author:, folder:, archived_at:, attachment_count: 0)
      create(:webhook_url, account:, events: ['template.archived'])

      # Initial Assert
      expect(template.reload.archived_at).to eq(archived_at)
      expect(SendTemplateArchivedWebhookRequestJob.jobs).to be_empty

      # Act
      delete "/api/templates/#{template.id}", headers: { 'x-auth-token': author.access_token.token }

      # Assert
      expect(response).to have_http_status(:ok)
      expect(template.reload.archived_at).to eq(archived_at)
      expect(SendTemplateArchivedWebhookRequestJob.jobs).to be_empty
    end
  end

  describe 'DELETE /templates/:id' do
    it 'keeps an archived template unchanged when the browser repeats the archive action' do
      # Arrange
      archived_at = 1.day.ago.change(usec: 0)
      template = create(:template, account:, author:, folder:, archived_at:, attachment_count: 0)
      create(:webhook_url, account:, events: ['template.archived'])
      sign_in(author)

      # Initial Assert
      expect(template.reload.archived_at).to eq(archived_at)
      expect(SendTemplateArchivedWebhookRequestJob.jobs).to be_empty

      # Act
      delete template_path(template)

      # Assert
      expect(response).to redirect_to(root_path)
      expect(template.reload.archived_at).to eq(archived_at)
      expect(SendTemplateArchivedWebhookRequestJob.jobs).to be_empty
    end
  end

  describe 'POST /api/templates/:id/clone' do
    it 'clones a template' do
      template = create(:template, account:,
                                   author:,
                                   folder:,
                                   external_id: SecureRandom.base58(10),
                                   preferences: template_preferences)

      expect do
        post "/api/templates/#{template.id}/clone", headers: { 'x-auth-token': author.access_token.token }, params: {
          name: 'Cloned Template Name',
          external_id: '123456'
        }.to_json
      end.to change(Template, :count)

      expect(response).to have_http_status(:ok)

      cloned_template = Template.last

      expect(cloned_template.name).to eq('Cloned Template Name')
      expect(cloned_template.external_id).to eq('123456')
      expect(response.parsed_body).to eq(JSON.parse(clone_template_body(cloned_template).to_json))
    end

    it 'skips source-account ACL rows that are invalid in a different destination account' do
      # Arrange
      destination_account = create(:account)
      create(:user, account: destination_account)
      platform_admin = create(:user, account:, role: User::PLATFORM_ADMIN_ROLE, email: 'platform-admin@example.com')
      foreign_user = create(:user, account:, email: 'foreign-user@example.com')
      template = create(:template, account:,
                                   author:,
                                   folder:,
                                   external_id: SecureRandom.base58(10),
                                   preferences: template_preferences)
      create(
        :content_access,
        user: foreign_user,
        securable: template,
        template_permission: ContentAccess::ADMIN_PERMISSION,
        submission_permission: ContentAccess::ADMIN_PERMISSION
      )

      # Initial Assert
      expect(template.content_accesses.count).to eq(1)

      # Act
      sign_in(platform_admin)
      expect do
        post template_clone_index_path(template), params: {
          template: { name: 'Cross Account Clone' },
          account_id: destination_account.id
        }
      end.to change(Template, :count).by(1)

      # Assert
      expect(response).to redirect_to(root_path)
      cloned_template = Template.order(:id).last
      expect(cloned_template.account).to eq(destination_account)
      expect(cloned_template.content_accesses).to be_empty
    end
  end

  describe 'PUT /templates/:id' do
    let(:template) do
      create(:template, account:,
                        author:,
                        folder:,
                        external_id: SecureRandom.base58(10),
                        preferences: template_preferences)
    end

    it 'persists field conditions through the browser template update path' do
      # Arrange
      sign_in(author)
      first_field = template.fields.find { |field| field['name'] == 'First Name' }
      condition_field = template.fields.find { |field| field['name'] == 'Birthday' }
      updated_fields = template.fields.deep_dup
      updated_fields.find { |field| field['uuid'] == first_field['uuid'] }['conditions'] = [
        {
          'field_uuid' => condition_field['uuid'],
          'action' => 'not_empty'
        }
      ]

      params = {
        template: {
          name: template.name,
          schema: template.schema,
          submitters: template.submitters,
          fields: updated_fields,
          variables_schema: template.variables_schema
        }
      }

      # Initial Assert
      expect(first_field['conditions']).to be_blank

      # Act
      put template_path(template), params: params

      # Assert
      expect(response).to have_http_status(:ok)
      persisted_field = template.reload.fields.find { |field| field['uuid'] == first_field['uuid'] }
      expect(persisted_field['conditions']).to eq(
        [
          {
            'field_uuid' => condition_field['uuid'],
            'action' => 'not_empty'
          }
        ]
      )
    end
  end

  private

  def template_body(template)
    template_attachment_uuid = template.schema.first['attachment_uuid']
    attachment = template.schema_documents.preload(:blob).find { |e| e.uuid == template_attachment_uuid }
    first_page_blob =
      ActiveStorage::Attachment.joins(:blob)
                               .where(blob: { filename: '0.png' })
                               .where(record_id: template.schema_documents.map(&:id),
                                      record_type: 'ActiveStorage::Attachment',
                                      name: :preview_images)
                               .preload(:blob)
                               .first
                               .blob

    {
      id: template.id,
      slug: template.slug,
      name: template.name,
      fields: template.fields,
      submitters: [
        {
          name: 'First Party',
          uuid: template.submitters.first['uuid']
        }
      ],
      author: {
        id: author.id,
        first_name: author.first_name,
        last_name: author.last_name,
        email: author.email
      },
      documents: [
        {
          id: template.documents.first.id,
          uuid: template.documents.first.uuid,
          url: ActiveStorage::Blob.proxy_url(attachment.blob, expires_at: Accounts::LINK_EXPIRES_AT),
          preview_image_url: ActiveStorage::Blob.proxy_url(first_page_blob, expires_at: Accounts::LINK_EXPIRES_AT),
          filename: 'sample-document.pdf'
        }
      ],
      preferences: {
        'request_email_subject' => 'Subject text',
        'request_email_body' => 'Body Text'
      },
      schema: [
        {
          attachment_uuid: template_attachment_uuid,
          name: 'sample-document'
        }
      ],
      variables_schema: template.variables_schema || {},
      shared_link: template.shared_link,
      author_id: author.id,
      archived_at: nil,
      created_at: template.created_at,
      updated_at: template.updated_at,
      folder_id: folder.id,
      folder_name: folder.name,
      source: 'native',
      external_id: template.external_id,
      application_key: template.external_id
    }
  end

  def clone_template_body(cloned_template)
    body = template_body(cloned_template).merge(source: 'api')
    body[:fields].each_with_index do |field, index|
      field.merge!(
        'submitter_uuid' => cloned_template.fields[index]['submitter_uuid'],
        'uuid' => cloned_template.fields[index]['uuid']
      )
    end

    body
  end
end

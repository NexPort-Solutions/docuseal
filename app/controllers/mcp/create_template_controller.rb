# frozen_string_literal: true

module Mcp
  class CreateTemplateController < McpBaseController
    SCHEMA = {
      name: 'create_template',
      title: 'Create Template',
      description: 'Create a template from a URL or base64-encoded file, or supply a name for an empty template.',
      inputSchema: {
        type: 'object',
        properties: {
          name: {
            type: 'string',
            description: 'Template name (defaults to the filename when a document is supplied)'
          },
          url: {
            type: 'string',
            description: 'URL of a PDF or DOCX file to upload'
          },
          file: {
            type: 'string',
            description: 'Base64-encoded document content'
          },
          filename: {
            type: 'string',
            description: 'Filename including extension for base64-encoded content'
          }
        }
      },
      annotations: {
        readOnlyHint: false,
        destructiveHint: false,
        idempotentHint: false,
        openWorldHint: true
      }
    }.freeze

    # rubocop:disable Metrics/MethodLength
    def call
      account = current_account
      folder = account.default_template_folder

      @template = Template.new(
        account:,
        author: current_user,
        folder:,
        source: :mcp,
        name: mcp_params['name'].presence,
        fields: [],
        schema: []
      )

      authorize!(:create, @template)

      unless content_permissions_resolver.can_create_template_in_folder?(folder)
        return render_tool_error('Not authorized to create templates in the default folder')
      end

      if mcp_params.values_at('name', 'file', 'url').all?(&:blank?)
        return render_tool_error('Provide a name, URL, or file')
      end

      if mcp_params['file'].present? || mcp_params['url'].present?
        tempfile = Tempfile.new
        attach_document(tempfile)
      else
        @template.save!
      end

      WebhookUrls.enqueue_events(@template, 'template.created')

      SearchEntries.enqueue_reindex(@template)

      render_tool_result(
        id: @template.id,
        name: @template.name,
        edit_url: edit_template_url(@template)
      )
    ensure
      tempfile&.close!
    end
    # rubocop:enable Metrics/MethodLength

    private

    def attach_document(tempfile)
      tempfile.binmode

      if mcp_params['file'].present?
        tempfile.write(Base64.decode64(mcp_params['file']))
        filename = mcp_params['filename'].presence || 'document.pdf'
      else
        url = mcp_params['url']
        tempfile.write(DownloadUtils.call(url, validate: true).body)
        filename = File.basename(URI.decode_www_form_component(url))
      end

      tempfile.rewind
      file = ActionDispatch::Http::UploadedFile.new(tempfile:, filename:, type: Marcel::MimeType.for(tempfile))
      @template.name ||= File.basename(filename, '.*')

      Template.transaction do
        @template.save!
        documents, = Templates::CreateAttachments.call(@template, { files: [file] }, extract_fields: true)
        if @template.fields.blank?
          @template.fields = Templates::ProcessDocument.normalize_attachment_fields(@template, documents)
        end
        @template.update!(schema: documents.map { |doc| { attachment_uuid: doc.uuid, name: doc.filename.base } })
      end
    end
  end
end

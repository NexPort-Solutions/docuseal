# frozen_string_literal: true

class QualifiedSigning
  Unavailable = Class.new(StandardError)
  DraftChanged = Class.new(StandardError)
  InvalidSignature = Class.new(StandardError)

  def initialize(submitter, field_uuid, request)
    @submitter = submitter
    @submission = submitter.submission
    @field_uuid = field_uuid
    @request = request
  end

  def start
    submitter.with_lock do
      validate_scope!
      signing_session = QualifiedSigningSession.find_or_initialize_by(submitter:)
      fingerprint = draft_sha256
      if signing_session.field_uuid == field_uuid && signing_session.draft_sha256 == fingerprint &&
         signing_session.expires_at.future?
        return EidEasySandbox.signing_url(signing_session.provider_document_id)
      end

      pdf = prepared_pdf
      provider_document_id = EidEasySandbox.prepare(pdf)
      signing_session.update!(field_uuid:, provider_document_id:, draft_sha256: fingerprint,
                              pdf_sha256: Digest::SHA256.hexdigest(pdf), pdf_size: pdf.bytesize,
                              expires_at: 1.day.from_now)
      SubmissionEvents.create_with_tracking_data(submitter, :start_verification, request,
                                                 field_uuid:, method: EidEasySandbox::METHOD, sandbox: true)

      EidEasySandbox.signing_url(provider_document_id)
    end
  end

  def finish
    submitter.with_lock do
      return if submitter.completed_at? && sandbox_confirmation?

      validate_scope!
      signing_session = QualifiedSigningSession.find_by(submitter:, field_uuid:)
      raise DraftChanged unless signing_session&.expires_at&.future? && signing_session.draft_sha256 == draft_sha256

      pdf = EidEasySandbox.download(signing_session.provider_document_id)
      verify_pdf!(pdf, signing_session)
      save_result!(pdf)
      signing_session.destroy!
    end
  end

  private

  attr_reader :submitter, :submission, :field_uuid, :request

  def validate_scope!
    submission.reload
    raise Unavailable unless open_sandbox_submission?

    Submissions.update_template_fields!(submission) if submission.template_fields.blank? && submission.template
    raise Unavailable unless supported_document?

    verification_fields = submission.template_fields.to_a.select { |field| field['type'] == 'verification' }
    field = verification_fields.first
    raise Unavailable unless verification_fields.one? && field['uuid'] == field_uuid &&
                             field['submitter_uuid'] == submitter.uuid && field['required'] == true &&
                             field['conditions'].blank? && field['readonly'].blank?
  end

  def open_sandbox_submission?
    EidEasySandbox.enabled_for?(submission) && submitter.email.to_s.end_with?('.test') &&
      !submitter.viewer? && !submitter.completed_at? && !submitter.declined_at? && !submission.completed_at? &&
      !submission.expired? && !submission.archived_at? && !submission.template&.archived_at? &&
      !submitter.account.archived_at?
  end

  def supported_document?
    submission.template_submitters.to_a.one? && submission.submitters.one? && submission.template_schema.to_a.one? &&
      original_attachment&.content_type == 'application/pdf' &&
      original_attachment.byte_size <= EidEasySandbox::MAX_PDF_BYTES
  end

  def sandbox_confirmation?
    submitter.submission_events.where(event_type: :complete_verification).any? do |event|
      event.data['sandbox'] == true && event.data['field_uuid'] == field_uuid
    end
  end

  def original_attachment
    submission.schema_documents.first
  end

  def draft_sha256
    Digest::SHA256.hexdigest([
      submitter.values.except(field_uuid).sort, submission.template_fields, submission.template_schema,
      original_attachment.blob_id, submitter.attachments.pluck(:blob_id, :created_at).sort
    ].to_json)
  end

  def prepared_pdf
    draft = Submitter.find(submitter.id)
    Submitters::SubmitValues.assign_completed_attributes(draft, request, pending_verification_uuid: field_uuid)
    pdf = Submissions::GenerateResultAttachments.generate_pdfs(draft).fetch(original_attachment.uuid)
    io = StringIO.new
    pdf.write(io, incremental: true, validate: false)
    raise Unavailable if io.size > EidEasySandbox::MAX_PDF_BYTES

    io.string
  end

  def verify_pdf!(pdf, signing_session)
    prefix = pdf.byteslice(0, signing_session.pdf_size)
    raise InvalidSignature unless Digest::SHA256.hexdigest(prefix) == signing_session.pdf_sha256

    io = StringIO.new(pdf)
    Pdfium::Document.open_io(io) do |document|
      signatures = document.signatures.select { |signature| signature.contents.present? }
      raise InvalidSignature unless signatures.one?

      signature = signatures.first
      raise InvalidSignature unless signature.byte_range[1] >= signing_session.pdf_size &&
                                    VerifyPdfSignature.verified_signature?(signature, io, []) &&
                                    !VerifyPdfSignature.unsigned_changes?(document, io, signature.signed_end)
    end
  end

  def save_result!(pdf)
    sha256 = Digest::SHA256.digest(pdf)
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(pdf),
                                                  filename: original_attachment.filename,
                                                  content_type: 'application/pdf', identify: false)
    metadata = { original_uuid: original_attachment.uuid, analyzed: true, sha256: Base64.urlsafe_encode64(sha256) }
    submitter.documents_attachments.create!(blob:, metadata:)
    LockEvent.create!(key: "result_attachments:#{submitter.id}", event_name: :complete)
    SubmissionEvents.create_with_tracking_data(submitter, :complete_verification, request,
                                               field_uuid:, method: EidEasySandbox::METHOD, sandbox: true,
                                               pdf_sha256: sha256.unpack1('H*'))
    Submitters::SubmitValues.call(submitter, ActionController::Parameters.new(completed: 'true'), request)
  end
end

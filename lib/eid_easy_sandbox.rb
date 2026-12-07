# frozen_string_literal: true

require 'net/http'

module EidEasySandbox
  ORIGIN = 'https://test.eideasy.com'
  METHOD = 'smart-id-signature'
  DOCUMENT_ID = /\A[a-zA-Z0-9_-]{20,128}\z/
  MAX_PDF_BYTES = 10.megabytes
  MAX_RESPONSE_BYTES = 2 * MAX_PDF_BYTES
  Error = Class.new(StandardError)
  NotSigned = Class.new(Error)

  module_function

  def enabled_for?(submission)
    submission.template_id.present? && ENV['EIDEASY_SANDBOX_TEMPLATE_ID'] == submission.template_id.to_s &&
      ENV['EIDEASY_SANDBOX_ACCOUNT_ID'] == submission.account_id.to_s &&
      ENV['EIDEASY_SANDBOX_CLIENT_ID'].present? && ENV['EIDEASY_SANDBOX_CLIENT_SECRET'].present?
  end

  def prepare(pdf)
    response = post('prepare-files-for-signing',
                    container_type: 'pdf', noemails: true,
                    files: [{ fileName: 'document.pdf', mimeType: 'application/pdf',
                              fileContent: Base64.strict_encode64(pdf) }])
    raise Error unless response['status'] == 'OK' && DOCUMENT_ID.match?(response['doc_id'].to_s)

    response.fetch('doc_id')
  end

  def signing_url(document_id)
    query = URI.encode_www_form(client_id: ENV.fetch('EIDEASY_SANDBOX_CLIENT_ID'), doc_id: document_id, country: 'EE')
    "#{ORIGIN}/sign_contract_external?#{query}"
  end

  def download(document_id)
    response = post('download-signed-file', doc_id: document_id)
    raise NotSigned unless response['status'] == 'OK'
    raise Error unless response['signing_method'] == METHOD

    pdf = Base64.strict_decode64(response.fetch('signed_file_contents'))
    raise Error if pdf.bytesize > MAX_PDF_BYTES || !pdf.start_with?('%PDF-')

    pdf
  rescue KeyError, ArgumentError, TypeError
    raise Error
  end

  def post(operation, **params)
    uri = URI("#{ORIGIN}/api/signatures/#{operation}")
    payload = params.merge(client_id: ENV.fetch('EIDEASY_SANDBOX_CLIENT_ID'),
                           secret: ENV.fetch('EIDEASY_SANDBOX_CLIENT_SECRET'))
    body = +''
    Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 15, write_timeout: 15) do |http|
      request = Net::HTTP::Post.new(uri, 'Content-Type' => 'application/json')
      request.body = payload.to_json
      http.request(request) do |response|
        raise NotSigned if operation == 'download-signed-file' && response.code == '404'
        raise Error unless response.is_a?(Net::HTTPSuccess)

        response.read_body do |chunk|
          body << chunk
          raise Error if body.bytesize > MAX_RESPONSE_BYTES
        end
      end
    end
    result = JSON.parse(body)
    raise Error unless result.is_a?(Hash)

    result
  rescue IOError, SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError, JSON::ParserError
    raise Error
  end
end

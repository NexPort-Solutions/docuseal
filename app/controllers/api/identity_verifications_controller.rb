# frozen_string_literal: true

module Api
  class IdentityVerificationsController < ApplicationController
    skip_before_action :authenticate_user!
    skip_authorization_check

    before_action :load_submitter

    rescue_from QualifiedSigning::Unavailable do
      render json: { error: 'Electronic identity signing is unavailable for this form.' }, status: :not_found
    end

    rescue_from QualifiedSigning::DraftChanged, Submitters::SubmitValues::ValidationError,
                Submitters::SubmitValues::RequiredFieldError do
      render json: { error: 'Review the form and complete all required fields before starting signing again.' },
             status: :unprocessable_content
    end

    rescue_from EidEasySandbox::Error, QualifiedSigning::InvalidSignature do
      render json: { error: 'The eID Easy signature could not be verified.' }, status: :bad_gateway
    end

    rescue_from EidEasySandbox::NotSigned do
      render json: { error: 'Finish signing on the eID Easy page, then check again.' }, status: :conflict
    end

    def create
      QualifiedSigning.new(@submitter, params[:field_uuid], request).finish

      render json: { completed_path: submit_form_completed_path(@submitter.slug) }
    end

    def update
      render json: { signing_url: QualifiedSigning.new(@submitter, params[:id], request).start }
    end

    private

    def load_submitter
      @submitter = Submitter.find_by(slug: params[:submitter_slug])

      return if Submitters::AuthorizedForForm.call(@submitter, current_user, request)

      raise QualifiedSigning::Unavailable
    end
  end
end

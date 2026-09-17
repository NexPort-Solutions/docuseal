# frozen_string_literal: true

class TemplatesRestoreController < ApplicationController
  load_and_authorize_resource :template

  def create
    authorize!(:update, @template)

    @template.update!(archived_at: nil)

    redirect_to template_path(@template), notice: I18n.t('template_has_been_unarchived')
  end
end

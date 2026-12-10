# frozen_string_literal: true

module SmsInvitations
  module SimulatedAcs
    module_function

    def deliver(recipient:, message:)
      return 'failed' unless SmsInvitations::PHONE_FORMAT.match?(recipient) && message.present?

      case ENV.fetch('DOCUSEAL_SMS_SIMULATED_OUTCOME', 'simulated')
      when 'simulated' then 'simulated'
      when 'suppressed' then 'suppressed'
      else 'failed'
      end
    end
  end
end

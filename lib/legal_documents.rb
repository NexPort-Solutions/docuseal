# frozen_string_literal: true

module LegalDocuments
  KEYS = [GlobalConfig::PRIVACY_POLICY_KEY, GlobalConfig::TERMS_OF_USE_KEY].freeze
  MAX_BYTES = 256.kilobytes
  TAGS = %w[p br h2 h3 h4 h5 h6 strong b em i u s del ol ul li blockquote a].freeze
  LINK_PREFIX = %r{\A(?:https?://|mailto:|\#|/(?!/))}i
  INVALID_LINK_CHARS = /[[:space:][:cntrl:]\\]/

  module_function

  def fetch(key)
    sanitize(GlobalConfig.find_by(key:)&.value)
  end

  def sanitize(value)
    return '' unless value.is_a?(String) && value.present?

    fragment = Nokogiri::HTML5.fragment(value)
    fragment.css('a[href]').each do |link|
      href = link['href'].strip

      if href.match?(LINK_PREFIX) && !href.match?(INVALID_LINK_CHARS)
        link['href'] = href
      else
        link.remove_attribute('href')
      end
    end

    ActionController::Base.helpers.sanitize(fragment.to_html, tags: TAGS, attributes: %w[href])
  end

  def text_present?(html)
    Nokogiri::HTML5.fragment(html.to_s).text.squish.present?
  end
end

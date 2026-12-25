# frozen_string_literal: true

module BdPayments
  # The client is set up wrongly: a bad option or override, or an API version
  # that is not the one the gateway answers in. Retrying never helps.
  class ConfigurationError < Error
  end
end

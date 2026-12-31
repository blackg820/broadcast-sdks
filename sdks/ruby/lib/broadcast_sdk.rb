require 'net/http'
require 'json'
require 'digest'
require 'openssl'
require 'uri'

module BroadcastSdk
  SDK_USER_AGENT = 'broadcast-sdk-ruby/3.0.0'
  LOOPBACK_HOSTS = %w[127.0.0.1 localhost ::1].freeze

  class Error < StandardError
    attr_reader :status_code, :retry_after
    def initialize(msg, code = 0, retry_after: nil)
      super(msg)
      @status_code = code
      @retry_after = retry_after
    end
  end
  class AuthenticationError < Error; end
  class AuthorizationError < Error; end
  class ValidationError < Error; end
  class NotFoundError < Error; end
  class ConflictError < Error; end
  class RateLimitError < Error; end
  class ServerError < Error; end
  class NetworkError < Error; end

  class Client
    def initialize(api_key: ENV['BROADCAST_API_KEY'], base_url: 'https://broadcast.blackt.uk', timeout: 30, max_get_retries: 2, lang: nil)
      raise AuthenticationError.new('API key required', 401) if api_key.to_s.strip.empty?
      @api_key = api_key.strip
      @base_url = validate_base_url(base_url)
      @timeout = timeout
      @max_get_retries = [max_get_retries.to_i, 0].max
      @lang = lang
    end

    def inspect
      "#<BroadcastSdk::Client base_url=#{@base_url.inspect} api_key='[REDACTED]'>"
    end
    alias to_s inspect

    def request(method, path, body: nil, auth: true)
      http_method = method.to_s.upcase
      can_retry = http_method == 'GET'
      attempts = can_retry ? (1 + @max_get_retries) : 1

      attempts.times do |i|
        uri = URI(@base_url + path)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == 'https'
        http.verify_mode = OpenSSL::SSL::VERIFY_PEER if http.use_ssl?
        http.open_timeout = 10
        http.read_timeout = @timeout

        req = Net::HTTP.const_get(http_method.capitalize).new(uri)
        req['Accept'] = 'application/json'
        req['User-Agent'] = SDK_USER_AGENT
        req['X-Lang'] = @lang if @lang && !@lang.empty?
        req['X-API-Key'] = @api_key if auth
        if body
          req['Content-Type'] = 'application/json'
          req.body = JSON.generate(body)
        end

        begin
          res = http.request(req)
        rescue StandardError => e
          if can_retry && i + 1 < attempts
            sleep([0.2 * (2**i) + rand * 0.08, 5.0].min)
            next
          end
          raise NetworkError.new("Network error: #{e.class}", 0)
        end

        code = res.code.to_i
        raise Error.new("Unexpected redirect HTTP #{code}; redirects are disabled", code) if code.between?(300, 399)

        raw = res.body.to_s
        data = if raw.strip.empty?
                 {}
               else
                 begin
                   JSON.parse(raw)
                 rescue JSON::ParserError
                   raise Error.new('Malformed JSON response from server', code) if code.between?(200, 299)
                   {}
                 end
               end
        return data if code.between?(200, 299)

        ra = res['retry-after']&.match?(/\A\d+\z/) ? res['retry-after'].to_i : nil
        if can_retry && (code == 429 || code >= 500) && i + 1 < attempts
          delay = ra ? [ra * 0.2, 5.0].min : [0.2 * (2**i) + rand * 0.08, 5.0].min
          sleep(delay)
          next
        end

        msg = data['message'] || "HTTP #{code}"
        raise AuthenticationError.new(msg, 401) if code == 401
        raise AuthorizationError.new(msg, 403) if code == 403
        raise ValidationError.new(msg, code) if code == 400 || code == 422
        raise NotFoundError.new(msg, 404) if code == 404
        raise ConflictError.new(msg, 409) if code == 409
        raise RateLimitError.new(msg, 429, retry_after: ra) if code == 429
        raise ServerError.new(msg, code) if code >= 500
        raise Error.new(msg, code)
      end
      raise NetworkError.new('Request failed', 0)
    end

    def health; request('Get', '/health', auth: false); end
    def get_types; request('Get', '/api/types', auth: false); end
    def get_languages; request('Get', '/api/languages', auth: false); end
    def send_broadcast(payload); p = payload.merge('process' => payload['process'] || 'run'); request('Post', '/api/broadcast', body: p); end
    def list_bots; request('Get', '/api/bots'); end
    def get_status(bot_id); request('Get', "/api/status/#{URI.encode_www_form_component(bot_id.to_s)}"); end
    def stop(bot_id:); request('Post', '/api/stop', body: { bot_id: bot_id }); end
    def list_campaigns; request('Get', '/api/campaigns'); end
    def get_campaign(id); request('Get', "/api/campaigns/#{URI.encode_www_form_component(id.to_s)}"); end
    def configure_cleanup(enabled:, callback_url: '', secret: '')
      request('Put', '/api/integrations/cleanup', body: { enabled: enabled, callback_url: callback_url, secret: secret })
    end

    def self.verify_webhook_secret(received, expected)
      return false if received.to_s.empty? || expected.to_s.empty?
      OpenSSL.fixed_length_secure_compare(Digest::SHA256.digest(received), Digest::SHA256.digest(expected))
    end

    private

    def validate_base_url(raw)
      cleaned = raw.to_s.strip.sub(%r{/+$}, '')
      uri = URI.parse(cleaned)
      raise ValidationError.new('base_url must use https:// (or http:// for localhost only)', 400) unless %w[https http].include?(uri.scheme)
      raise ValidationError.new('base_url must not contain embedded credentials', 400) if uri.userinfo
      raise ValidationError.new('base_url must include a valid host', 400) if uri.host.to_s.empty?
      if uri.scheme == 'http' && !LOOPBACK_HOSTS.include?(uri.host.downcase.delete('[]'))
        raise ValidationError.new('HTTPS is required for non-localhost base_url', 400)
      end
      cleaned
    rescue URI::InvalidURIError
      raise ValidationError.new('base_url must be a valid https:// URL', 400)
    end
  end
end

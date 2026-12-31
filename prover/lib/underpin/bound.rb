module Underpin
  # An upper bound for the share of requests that get a wrong answer. It is valid at every moment at once, so it
  # may be read after every request. For the true rate p,
  #   M = B(a + k, b + n - k) / (B(a, b) p^k (1 - p)^(n - k))
  # starts at 1 and is a martingale, so it ever reaches 1 / alpha with probability alpha at most (Ville). The
  # bound is the largest p that has not been ruled out this way.
  module Bound
    # Chosen for a target of 0.1 %: 4,741 clean requests reach it. A prior must be fixed before the first request.
    PRIOR = [1, 1000].freeze

    module_function

    def upper(mismatches:, requests:, alpha: 0.05, prior: PRIOR)
      check(mismatches, requests, alpha, prior)
      return 1.0 if mismatches == requests
      low, high = mismatches.fdiv(requests), 1.0
      # M only grows above k / n. The upper end is returned, so rounding never makes the bound too small.
      loop do
        middle = (low + high) / 2
        return high if middle <= low || middle >= high
        ruled_out?(middle, mismatches, requests, alpha, prior) ? high = middle : low = middle
      end
    end

    def ruled_out?(rate, mismatches, requests, alpha, prior)
      a, b = prior
      hits = mismatches.zero? ? 0.0 : mismatches * Math.log(rate)
      log_m = log_beta(a + mismatches, b + requests - mismatches) - log_beta(a, b) -
              hits - (requests - mismatches) * Math.log1p(-rate)
      log_m >= -Math.log(alpha)
    end

    def log_beta(a, b) = Math.lgamma(a)[0] + Math.lgamma(b)[0] - Math.lgamma(a + b)[0]

    def check(mismatches, requests, alpha, prior)
      counts = mismatches.is_a?(Integer) && requests.is_a?(Integer) && mismatches.between?(0, requests)
      raise ArgumentError, "mismatches must be a count between 0 and requests" unless counts
      raise ArgumentError, "alpha must lie between 0 and 1" unless alpha > 0 && alpha < 1
      raise ArgumentError, "the prior needs two positive numbers" unless prior.size == 2 && prior.all?(&:positive?)
    end
    private_class_method :ruled_out?, :log_beta, :check
  end
end

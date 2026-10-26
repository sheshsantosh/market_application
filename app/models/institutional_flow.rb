# frozen_string_literal: true

class InstitutionalFlow < ApplicationRecord
  validates :record_date, presence: true, uniqueness: true

  serialize :heavyweights_data, coder: JSON, type: Array

  scope :latest_first, -> { order(record_date: :desc) }

  def self.today_or_latest
    find_by(record_date: Date.current) || latest_first.first
  end

  def bullish?
    sentiment.to_s.include?("BULLISH")
  end

  def bearish?
    sentiment.to_s.include?("BEARISH")
  end

  def neutral?
    sentiment.to_s.include?("NEUTRAL")
  end

  def formatted_fii_net
    sign = fii_net >= 0 ? "+" : ""
    "#{sign}₹#{ActionController::Base.helpers.number_with_delimiter(sprintf('%.2f', fii_net))} Cr"
  end

  def formatted_dii_net
    sign = dii_net >= 0 ? "+" : ""
    "#{sign}₹#{ActionController::Base.helpers.number_with_delimiter(sprintf('%.2f', dii_net))} Cr"
  end

  def formatted_total_net
    sign = total_net >= 0 ? "+" : ""
    "#{sign}₹#{ActionController::Base.helpers.number_with_delimiter(sprintf('%.2f', total_net))} Cr"
  end
end


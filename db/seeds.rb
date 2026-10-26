# Seed initial Indian market instruments, options chain, indices, and demo account
puts "Seeding Indian Market Data (Nifty 50, Sensex, Bank Nifty, Equities & Options)..."
MarketDataService.seed_initial_data!

# Create default demo trader user
default_user = User.find_or_initialize_by(email_address: "trader@nifty.com")
default_user.password = "password123"
default_user.password_confirmation = "password123"
default_user.save!

account = Account.default_account
account.update!(user: default_user)

puts "Done! Seeded #{Instrument.count} instruments, #{Account.count} accounts, and demo positions."
puts "Default Trader User: trader@nifty.com / password123"

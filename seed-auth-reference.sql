-- Reference data for the Auth Service database (ekyc_auth).
-- Same values as cross-provider-ekyc-auth-portal/packages/db/src/seeds/reference-seed.ts
-- Safe to run more than once.
--   psql -U postgres -d ekyc_auth -f seed-auth-reference.sql

INSERT INTO member_types (code, name_en, name_km, description) VALUES
  ('BANK',             'Bank',             'ធនាគារ',                      'Traditional banking institutions'),
  ('FINTECH',          'Fintech',          'ស្ថាប័នហិរញ្ញវត្ថុឌីជីថល',          'Digital financial companies'),
  ('COMPANY',          'Company',          'ក្រុមហ៊ុន',                     'Corporate or business entity'),
  ('INDIVIDUAL',       'Individual',       'បុគ្គល',                       'Personal user'),
  ('GOVERNMENT',       'Government',       'រដ្ឋាភិបាល',                    'Government institutions or agencies'),
  ('NGO',              'NGO',              'អង្គការមិនមែនរដ្ឋាភិបាល',            'Non-profit organizations'),
  ('MERCHANT',         'Merchant',         'អ្នកលក់',                      'Vendors or sellers'),
  ('PARTNER',          'Partner',          'ភាគីដៃគូ',                     'Strategic business partners'),
  ('INSURANCE',        'Insurance',        'ក្រុមហ៊ុនធានារ៉ាប់រង',              'Insurance providers'),
  ('PAYMENT_PROVIDER', 'Payment Provider', 'អ្នកផ្ដល់សេវាបង់ប្រាក់',            'Payment service providers'),
  ('EDUCATION',        'Education',        'ស្ថាប័នអប់រំ',                   'Schools, universities, or training institutes')
ON CONFLICT (code) DO NOTHING;

INSERT INTO member_roles (code, name_en, name_km, description) VALUES
  ('REQUESTER', 'Requester', 'អ្នកស្នើសុំ',   'Sends requests in the system'),
  ('PROVIDER',  'Provider',  'អ្នកផ្ដល់សេវា', 'Provides data or services')
ON CONFLICT (code) DO NOTHING;

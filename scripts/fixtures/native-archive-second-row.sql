-- Disposable Web c655e89 E2E fixture only. Making its older synthetic inbound
-- managed gives the native selected-restore contract a second visible row.
-- Never apply this to a hosted/real database.
UPDATE email_messages
SET mail_domain_id = '00000000-0000-4000-8000-000000000011',
    mail_address_id = '00000000-0000-4000-8000-000000000021',
    recipient_status = 'managed'
WHERE id = 'e2e-deep-inbound-message'
  AND owner_user_id = 'e2e-admin-user'
  AND subject = 'E2E Deep Link Target'
  AND mail_address_id IS NULL;

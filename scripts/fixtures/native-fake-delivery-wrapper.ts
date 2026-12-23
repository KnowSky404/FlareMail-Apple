import worker from './index';
import type { CloudflareEnv } from '../src/lib/server/cloudflare';

export default {
  async fetch(request: Request, env: CloudflareEnv, ctx: ExecutionContext) {
    const url = new URL(request.url);
    const approved = url.hostname === '127.0.0.1' &&
      env.APP_ENV === 'development' && env.OUTBOUND_PROVIDER === 'demo' &&
      env.ALLOW_FAKE_SERVICES === 'true' && !env.RESEND_API_KEY &&
      env.AUTO_REPLY_ENABLED === 'false' && env.INBOUND_NOTIFICATION_ENABLED === 'false' &&
      env.TELEGRAM_ENABLED === 'false';
    if (!approved) return new Response(null, { status: 503 });
    if (url.pathname === '/__native_fake_delivery/test') {
      return request.method === 'GET'
        ? Response.json({ syntheticFakeProvider: true })
        : new Response(null, { status: 405 });
    }
    if (url.pathname === '/api/workspace/session') return worker.fetch(request, env, ctx);
    if (url.pathname === '/api/workspace/mail-identities' && request.method === 'GET') {
      return worker.fetch(request, env, ctx);
    }
    if (url.pathname === '/api/workspace/mailbox' && request.method === 'GET') {
      return worker.fetch(request, env, ctx);
    }
    if (url.pathname === '/api/workspace/messages/email%3Ae2e-html-inbox-message/detail' && request.method === 'GET') {
      return worker.fetch(request, env, ctx);
    }
    if (url.pathname !== '/api/send' || request.method !== 'POST') return new Response(null, { status: 404 });
    const input = await request.clone().json() as Record<string, unknown>;
    const newMessage = input.to === 'recipient@flaremail.test' &&
      input.subject === 'Synthetic native fake delivery' && input.body === 'Disposable plain-text fake-delivery fixture.';
    const originalId = '<e2e-html-inbox-message@flaremail.test>';
    const reply = input.to === 'support@flaremail.test' && input.subject === 'Re: E2E HTML Safety' &&
      input.body === 'Disposable synthetic reply.' && input.inReplyTo === originalId && input.references === originalId;
    const allowedFields = new Set(['to', 'subject', 'body', 'senderAddressId', ...(reply ? ['inReplyTo', 'references'] : [])]);
    if (Object.keys(input).some(key => !allowedFields.has(key)) || (!newMessage && !reply) ||
        input.senderAddressId !== '00000000-0000-4000-8000-000000000021' ||
        !request.headers.get('Idempotency-Key') || request.headers.get('Origin') !== url.origin) {
      return new Response(null, { status: 422 });
    }
    return worker.fetch(request, env, ctx);
  }
};

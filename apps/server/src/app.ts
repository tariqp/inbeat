import express, { type NextFunction, type Request, type Response } from 'express';
import { requireBearerAuth } from '@modelcontextprotocol/sdk/server/auth/middleware/bearerAuth.js';
import { mcpAuthRouter } from '@modelcontextprotocol/sdk/server/auth/router.js';
import { StreamableHTTPServerTransport } from '@modelcontextprotocol/sdk/server/streamableHttp.js';
import type { JWTVerifyGetKey } from 'jose';
import project from '../../../package.json' with { type: 'json' };
import { createApi } from './api.ts';
import { createAuth, SCOPES } from './auth.ts';
import type { Config } from './config.ts';
import { appleKeys } from './identity.ts';
import { createMcp } from './mcp.ts';
import type { Store } from './store.ts';

export function createApp(config: Config, store: Store, keys: JWTVerifyGetKey = appleKeys()) {
  const app = express();
  app.disable('x-powered-by');
  // With an https address there is a proxy in front, as this server speaks plain http.
  if (config.publicUrl.startsWith('https:')) app.set('trust proxy', 1);

  const auth = createAuth(config, store, keys);
  const mcpUrl = new URL(`${config.publicUrl}/mcp`);

  app.get('/health', (_req, res) => void res.json({ ok: true, version: project.version }));
  app.use('/api', createApi(config, store, keys));
  app.use('/login', auth.pages);
  app.use(
    mcpAuthRouter({
      provider: auth.provider,
      issuerUrl: new URL(config.publicUrl),
      resourceServerUrl: mcpUrl,
      scopesSupported: SCOPES,
      resourceName: 'inbeat',
      // Hosted agents share a few addresses, so the default of 50 per address is too low.
      tokenOptions: { rateLimit: { windowMs: 60_000, max: 600 } },
    }),
  );

  const bearer = requireBearerAuth({
    verifier: auth.provider,
    resourceMetadataUrl: `${config.publicUrl}/.well-known/oauth-protected-resource/mcp`,
  });
  app.post('/mcp', bearer, express.json({ limit: '256kb' }), async (req, res) => {
    const server = await createMcp(store, req.auth!);
    const transport = new StreamableHTTPServerTransport({ sessionIdGenerator: undefined, enableJsonResponse: true });
    res.on('close', () => {
      void transport.close();
      void server.close();
    });
    await server.connect(transport);
    await transport.handleRequest(req, res, req.body);
  });
  app.all('/mcp', bearer, (_req, res) => void res.set('Allow', 'POST').sendStatus(405));

  app.use((error: { status?: number }, _req: Request, res: Response, next: NextFunction) => {
    if (res.headersSent) return next(error);
    const status = error.status && error.status < 500 ? error.status : 500;
    if (status === 500) console.error(error);
    res.status(status).json({ error: status === 500 ? 'Something went wrong' : 'Bad request' });
  });
  return app;
}

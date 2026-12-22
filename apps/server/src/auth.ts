import { randomInt } from 'node:crypto';
import express, { type Request, type Response } from 'express';
import { rateLimit } from 'express-rate-limit';
import { InvalidGrantError, InvalidScopeError, InvalidTargetError, InvalidTokenError } from '@modelcontextprotocol/sdk/server/auth/errors.js';
import type { AuthorizationParams, OAuthServerProvider } from '@modelcontextprotocol/sdk/server/auth/provider.js';
import type { OAuthClientInformationFull } from '@modelcontextprotocol/sdk/shared/auth.js';
import type { Config } from './config.ts';
import { type Keys, type Provider, signInUrl, verifyIdentity, webClientId } from './identity.ts';
import { consentPage, messagePage, signInPage } from './pages.ts';
import { secret, sha256, type Store } from './store.ts';

export const SCOPES = ['health:read', 'workouts:send'];
const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
export const APP_CALLBACK = 'inbeat://signed-in';

/** A sign-in in progress, tied by cookie to the browser that started it. */
interface LoginRequest {
  browser: string;
  challenge: string; // for the ID token nonce
  userId?: string;
  attempts?: number;
  agent?: { clientId: string; name: string; redirectUri: string; codeChallenge: string; state?: string; scopes: string[] };
  app?: { codeChallenge: string };
}
interface Grant {
  userId: string;
  clientId: string;
  name: string;
  redirectUri: string;
  codeChallenge: string;
  scopes: string[];
}

export function createAuth(config: Config, store: Store, keys: Keys) {
  const secure = config.publicUrl.startsWith('https:');
  const resource = `${config.publicUrl}/mcp`;

  async function startLogin(req: Request, res: Response, login: Pick<LoginRequest, 'agent' | 'app'>) {
    const browser = readCookie(req) ?? secret();
    // Apple and Google return with a cross-site POST, which only carries SameSite=None cookies.
    res.cookie('inbeat_login', browser, { httpOnly: true, secure, sameSite: secure ? 'none' : 'lax', maxAge: HOUR, path: '/login' });
    const id = await store.putPending('login', { ...login, browser: sha256(browser), challenge: secret() }, 15 * MINUTE);
    res.redirect(303, `/login?r=${id}`);
  }

  const provider: OAuthServerProvider = {
    clientsStore: {
      getClient: (id) => store.client(id),
      async registerClient(client) {
        const info = client as OAuthClientInformationFull;
        await store.addClient(info);
        return info;
      },
    },
    async authorize(client, params: AuthorizationParams, res) {
      checkResource(params.resource);
      const scopes = params.scopes?.length ? params.scopes : SCOPES;
      if (scopes.some((s) => !SCOPES.includes(s))) throw new InvalidScopeError(`Known scopes: ${SCOPES.join(' ')}`);
      await startLogin(res.req, res, {
        agent: {
          clientId: client.client_id,
          name: (client.client_name || 'An agent').slice(0, 60),
          redirectUri: params.redirectUri,
          codeChallenge: params.codeChallenge,
          state: params.state,
          scopes,
        },
      });
    },
    async challengeForAuthorizationCode(client, code) {
      const grant = await store.peekPending<Grant>('grant', code);
      if (!grant || grant.clientId !== client.client_id) throw new InvalidGrantError('Unknown or expired code');
      return grant.codeChallenge;
    },
    async exchangeAuthorizationCode(client, code, _verifier, redirectUri, target) {
      checkResource(target);
      const grant = await store.takePending<Grant>('grant', code);
      if (!grant || grant.clientId !== client.client_id || (redirectUri && redirectUri !== grant.redirectUri)) {
        throw new InvalidGrantError('Unknown or expired code');
      }
      return reply(await store.connectAgent(grant.userId, grant.clientId, grant.name, grant.scopes), grant.scopes);
    },
    async exchangeRefreshToken(client, refreshToken, scopes, target) {
      checkResource(target);
      const agent = await store.agentByToken('refresh', refreshToken);
      if (!agent || agent.client_id !== client.client_id) throw new InvalidGrantError('Unknown or expired refresh token');
      const granted = agent.scopes.split(' ');
      if (scopes?.some((s) => !granted.includes(s))) throw new InvalidScopeError('Scope was not granted');
      return reply(await store.refreshAgent(agent, refreshToken), granted);
    },
    async verifyAccessToken(token) {
      const agent = await store.agentByToken('access', token);
      if (!agent) throw new InvalidTokenError('Unknown or expired token');
      return {
        token,
        clientId: agent.client_id,
        scopes: agent.scopes.split(' '),
        expiresAt: Math.floor(agent.expires_at / 1000),
        resource: new URL(resource),
        extra: { agent },
      };
    },
    async revokeToken(client, { token }) {
      const agent = (await store.agentByToken('refresh', token)) ?? (await store.agentByToken('access', token));
      if (agent?.client_id === client.client_id) await store.removeAgent(agent.user_id, agent.id);
    },
  };

  function checkResource(target?: URL) {
    if (target && target.href.replace(/\/$/, '') !== resource && target.href.replace(/\/$/, '') !== config.publicUrl) {
      throw new InvalidTargetError(`This server only issues tokens for ${resource}`);
    }
  }
  const reply = (tokens: { access: string; refresh: string; expiresIn: number }, scopes: string[]) => ({
    access_token: tokens.access,
    refresh_token: tokens.refresh,
    token_type: 'bearer',
    expires_in: tokens.expiresIn,
    scope: scopes.join(' '),
  });

  // ---- The web pages: sign in, then approve the agent ----

  const pages = express.Router();
  pages.use(express.urlencoded({ extended: false, limit: '32kb' }));
  pages.use((_req, res, next) => {
    res.set({
      'Cache-Control': 'no-store',
      'Referrer-Policy': 'no-referrer',
      'X-Content-Type-Options': 'nosniff',
      'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'",
    });
    next();
  });
  const strict = rateLimit({ windowMs: 10 * MINUTE, limit: 30, standardHeaders: true, legacyHeaders: false });

  async function currentLogin(req: Request, res: Response, id: unknown) {
    const login = typeof id === 'string' ? await store.peekPending<LoginRequest>('login', id) : undefined;
    const browser = readCookie(req);
    if (!login || !browser || sha256(browser) !== login.browser) {
      res.status(400).send(messagePage('This page has expired', 'Go back and start again.'));
      return undefined;
    }
    return { id: id as string, login };
  }
  const save = (id: string, login: LoginRequest) => store.putPending('login', login, 15 * MINUTE, id);
  const showSignIn = (res: Response, id: string, login: LoginRequest, error?: string) =>
    res.status(error ? 400 : 200).send(
      signInPage({ request: id, agent: login.agent?.name, apple: !!config.appleServiceId, google: !!config.googleClientId, error }),
    );

  /** The iPhone app opens this for Google; Apple sign-in happens natively in the app. */
  pages.get('/app', strict, async (req, res) => {
    const codeChallenge = req.query.code_challenge;
    if (typeof codeChallenge !== 'string' || !/^[\w-]{43}$/.test(codeChallenge)) {
      res.status(400).send(messagePage('Something is missing', 'Start the sign-in from the inbeat app.'));
      return;
    }
    await startLogin(req, res, { app: { codeChallenge } });
  });

  pages.get('/', async (req, res) => {
    const current = await currentLogin(req, res, req.query.r);
    if (!current) return;
    const { id, login } = current;
    const user = login.userId && (await store.user(login.userId));
    if (!user || !login.agent) return void showSignIn(res, id, login);
    res.send(
      consentPage({
        request: id,
        agent: login.agent.name,
        returnsTo: new URL(login.agent.redirectUri).host || login.agent.redirectUri,
        canSend: login.agent.scopes.includes('workouts:send'),
      }),
    );
  });

  pages.get('/start/:provider', strict, async (req, res) => {
    const current = await currentLogin(req, res, req.query.r);
    if (!current) return;
    const provider = req.params.provider as Provider;
    if (!['apple', 'google'].includes(provider) || !webClientId(config, provider)) return void res.sendStatus(404);
    res.redirect(303, signInUrl(config, provider, current.id, current.login.challenge));
  });

  pages.post('/callback/:provider', strict, async (req, res) => {
    const current = await currentLogin(req, res, req.body?.state);
    if (!current) return;
    const { id, login } = current;
    const provider = req.params.provider as Provider;
    const audience = ['apple', 'google'].includes(provider) ? webClientId(config, provider) : undefined;
    if (!audience) return void res.sendStatus(404);
    if (typeof req.body.id_token !== 'string') return void showSignIn(res, id, login, 'Sign-in was cancelled.');
    let who;
    try {
      who = await verifyIdentity(config, keys, provider, audience, req.body.id_token, login.challenge);
    } catch {
      return void showSignIn(res, id, login, 'Sign-in did not work. Try again.');
    }
    if (login.app) {
      const user = await store.signIn(who, config.maxUsers);
      if (!user) return void showSignIn(res, id, login, 'This server does not accept new accounts.');
      await store.takePending('login', id);
      const code = await store.putPending('app-code', { userId: user.id, codeChallenge: login.app.codeChallenge }, 2 * MINUTE);
      return void res.redirect(303, `${APP_CALLBACK}?code=${code}`);
    }
    // Accounts are created in the app only, so nobody approves an agent for a new, empty account.
    const user = await store.findUser(who.provider, who.subject);
    if (!user) return void showSignIn(res, id, login, 'No inbeat account uses this sign-in. Use the code from the app.');
    await save(id, { ...login, userId: user.id });
    res.redirect(303, `/login?r=${id}`);
  });

  pages.post('/code', strict, async (req, res) => {
    const current = await currentLogin(req, res, req.body?.r);
    if (!current) return;
    const { id, login } = current;
    if (!login.agent) return void res.sendStatus(400);
    if ((login.attempts ?? 0) >= 5) {
      await store.takePending('login', id);
      return void res.status(400).send(messagePage('Too many tries', 'Start again from your agent.'));
    }
    const code = String(req.body.code ?? '').toUpperCase().replace(/[^A-Z0-9]/g, '');
    const pair = await store.takePending<{ userId: string }>('pair', code);
    if (!pair) {
      await save(id, { ...login, attempts: (login.attempts ?? 0) + 1 });
      return void showSignIn(res, id, login, 'That code is wrong or has expired.');
    }
    await save(id, { ...login, userId: pair.userId });
    res.redirect(303, `/login?r=${id}`);
  });

  pages.post('/decide', async (req, res) => {
    const current = await currentLogin(req, res, req.body?.r);
    if (!current) return;
    const { id, login } = current;
    if (!login.agent || !login.userId || !(await store.user(login.userId))) return void res.sendStatus(400);
    await store.takePending('login', id);
    const { state, ...agent } = login.agent;
    const back = new URL(agent.redirectUri);
    if (state !== undefined) back.searchParams.set('state', state);
    const scopes = agent.scopes.filter((s) => s !== 'workouts:send' || req.body.send === '1');
    if (req.body.allow === '1' && scopes.length) {
      const grant: Grant = { ...agent, userId: login.userId, scopes };
      back.searchParams.set('code', await store.putPending('grant', grant, 5 * MINUTE));
    } else {
      back.searchParams.set('error', 'access_denied');
    }
    res.redirect(303, back.href);
  });

  return { provider, pages, strict };
}

const ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
/** The one-time code the app shows, typed into the approval page. */
export async function createPairCode(store: Store, userId: string) {
  const code = Array.from({ length: 8 }, () => ALPHABET[randomInt(ALPHABET.length)]).join('');
  await store.putPending('pair', { userId }, 10 * MINUTE, code);
  return `${code.slice(0, 4)}-${code.slice(4)}`;
}

function readCookie(req: Request) {
  const match = /(?:^|;\s*)inbeat_login=([\w-]{43})(?:;|$)/.exec(req.headers.cookie ?? '');
  return match?.[1];
}

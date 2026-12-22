import express, { type NextFunction, type Request, type Response } from 'express';
import { rateLimit } from 'express-rate-limit';
import { z } from 'zod';
import { cleanCode, createCode } from './auth.ts';
import { brandOf } from './brands.ts';
import type { Config } from './config.ts';
import type { JWTVerifyGetKey } from 'jose';
import { verifyIdentity } from './identity.ts';
import { KINDS } from './kinds.ts';
import type { Store } from './store.ts';
import { isTimeZone } from './time.ts';

const HOUR = 3_600_000;

const sampleSchema = z.object({
  id: z.string().min(1).max(100),
  kind: z.enum(KINDS).exclude(['heart_rate']),
  start: z.number().int().nonnegative(),
  end: z.number().int().nonnegative(),
  value: z.number().optional(),
  data: z.record(z.string(), z.union([z.string().max(200), z.number(), z.boolean(), z.null(), z.array(z.number().nullable()).max(1000)])).optional(),
});
const hour = z.number().int().nonnegative().refine((ms) => ms % HOUR === 0, 'Must be a whole hour');
const heartRateSchema = z
  .object({
    from: hour,
    to: hour,
    hours: z
      .array(z.object({
        start: hour,
        // Second of the hour, bpm, second, bpm, …
        readings: z.array(z.number().min(0).max(3600)).min(2).max(7200).refine((r) => r.length % 2 === 0, 'Must be pairs'),
      }))
      .max(24 * 31),
  })
  .refine((h) => new Set(h.hours.map((x) => x.start)).size === h.hours.length, 'Each hour once')
  .refine((h) => h.hours.every((x) => x.start >= h.from && x.start < h.to), 'Hours must lie between from and to');
const syncSchema = z.object({
  timezone: z.string().refine(isTimeZone, 'Unknown time zone'),
  samples: z.array(sampleSchema).max(5000).default([]),
  deleted: z.array(z.string().max(100)).max(5000).default([]),
  heart_rate: heartRateSchema.optional(),
});

/** The API the iPhone app uses. */
export function createApi(config: Config, store: Store, keys: JWTVerifyGetKey) {
  const api = express.Router();
  api.use(express.json({ limit: '4mb' }));
  api.use((_req, res, next) => {
    res.set('Cache-Control', 'no-store');
    next();
  });
  const strict = rateLimit({ windowMs: 10 * 60_000, limit: 30, standardHeaders: true, legacyHeaders: false });

  api.get('/info', (_req, res) => {
    res.json({ name: 'inbeat', url: config.publicUrl, mcp_url: `${config.publicUrl}/mcp` });
  });

  api.post('/auth/challenge', strict, async (_req, res) => {
    res.json({ challenge: await store.putPending('challenge', {}, 10 * 60_000) });
  });

  api.post('/auth/apple', strict, async (req, res) => {
    const body = z.object({ identity_token: z.string(), challenge: z.string() }).parse(req.body);
    if (!(await store.takePending('challenge', body.challenge))) return void fail(res, 401, 'Sign-in expired. Try again.');
    let who;
    try {
      who = await verifyIdentity(config, keys, config.appleAppId, body.identity_token, body.challenge);
    } catch {
      return void fail(res, 401, 'Apple sign-in could not be verified.');
    }
    const user = await store.signIn(who, config.maxUsers);
    if (!user) return void fail(res, 403, 'This server does not accept new accounts.');
    res.json({ token: await store.createAppSession(user.id) });
  });

  /** For people who run their own server and do not want to use Apple. Only invite.ts makes these codes. */
  api.post('/auth/code', strict, async (req, res) => {
    const { code } = z.object({ code: z.string().max(20) }).parse(req.body);
    const key = cleanCode(code);
    const known = await store.peekPending<{ name: string; reusable?: boolean }>('sign-in', key);
    const invited = known?.reusable ? known : await store.takePending<{ name: string }>('sign-in', key);
    if (!invited) return void fail(res, 401, 'That code is wrong or has expired.');
    const user = await store.signIn({ provider: 'code', subject: invited.name }, config.maxUsers);
    if (!user) return void fail(res, 403, 'This server does not accept new accounts.');
    res.json({ token: await store.createAppSession(user.id) });
  });

  // ---- Everything below needs the app's token ----
  api.use(async (req, res, next) => {
    const token = /^Bearer (.+)$/i.exec(req.headers.authorization ?? '')?.[1];
    const userId = token && (await store.appSession(token));
    if (!userId) return void fail(res, 401, 'Signed out');
    res.locals.userId = userId;
    next();
  });
  const me = (res: Response) => res.locals.userId as string;

  api.get('/me', async (_req, res) => {
    const user = (await store.user(me(res)))!;
    res.json({
      email: user.email, provider: user.provider, allow_send: !!user.allow_send, synced_at: user.synced_at,
      consented: await store.hasShared(user.id),
    });
  });
  api.patch('/me', async (req, res) => {
    const { allow_send } = z.object({ allow_send: z.boolean() }).parse(req.body);
    await store.setAllowSend(me(res), allow_send);
    res.sendStatus(204);
  });
  api.delete('/me', async (_req, res) => {
    await store.deleteUser(me(res));
    res.sendStatus(204);
  });
  api.post('/signout', async (req, res) => {
    await store.deleteToken(req.headers.authorization!.slice(7));
    res.sendStatus(204);
  });

  /** What the user chose to share, with the words the app showed them. */
  api.post('/consent', async (req, res) => {
    const body = z.object({ kinds: z.array(z.enum(KINDS)).max(KINDS.length), allow_send: z.boolean(), text: z.string().min(1).max(4000) }).parse(req.body);
    await store.share(me(res), body.kinds, body.allow_send, body.text);
    res.sendStatus(204);
  });
  api.post('/sync', async (req, res) => {
    await store.sync(me(res), syncSchema.parse(req.body));
    res.sendStatus(204);
  });
  /** Turning a kind off in the app also removes what was already sent. */
  api.delete('/samples/:kind', async (req, res) => {
    await store.deleteKind(me(res), z.enum(KINDS).parse(req.params.kind));
    res.sendStatus(204);
  });

  api.get('/agents', async (_req, res) => {
    const agents = await store.agents(me(res));
    res.json(agents.map(({ id, name, scopes, last_action, last_used_at, client }) => ({
      id, name, brand: brandOf((JSON.parse(client) as { redirect_uris: string[] }).redirect_uris), last_action, last_used_at, can_send: scopes.split(' ').includes('workouts:send'),
    })));
  });
  api.delete('/agents/:id', async (req, res) => {
    await store.removeAgent(me(res), req.params.id);
    res.sendStatus(204);
  });
  api.post('/pair', strict, async (_req, res) => {
    res.json({ code: await createCode(store, 'pair', { userId: me(res) }), expires_in: 600 });
  });

  api.get('/workouts', async (_req, res) => {
    res.json(await store.plannedWorkouts(me(res)));
  });
  api.patch('/workouts/:id', async (req, res) => {
    const body = z.object({ status: z.enum(['on_watch', 'failed']), error: z.string().max(300).optional() }).parse(req.body);
    await store.setWorkoutStatus(me(res), req.params.id, body.status, body.error ?? null);
    res.sendStatus(204);
  });
  /** The app calls this after taking the workout off the watch. */
  api.delete('/workouts/:id', async (req, res) => {
    await store.deleteWorkout(me(res), req.params.id);
    res.sendStatus(204);
  });

  api.use((_req, res) => fail(res, 404, 'Not found'));
  api.use((error: unknown, _req: Request, res: Response, next: NextFunction) => {
    if (error instanceof z.ZodError) return void fail(res, 400, z.prettifyError(error));
    next(error);
  });
  return api;
}

const fail = (res: Response, status: number, error: string) => res.status(status).json({ error });

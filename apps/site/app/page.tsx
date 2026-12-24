import { Agents, Footer, GitHub, SOURCE, Themed } from './parts';

const APP_STORE = 'https://apps.apple.com/us/app/inbeat-health-for-agents/id6850642113';
const GUIDE = `${SOURCE}/blob/main/docs/self-hosting.md`;
const START = `# with .env and compose.yml from the guide
docker compose up -d

# a code to sign in to the app
docker compose exec server \\
  node src/invite.ts ana`;

export default function Home() {
  return (
    <>
      <header className="wrap top">
        <a href="#main" data-testid="logo"><Themed name="logo" type="svg" alt="inbeat" width={126} height={22} /></a>
        <nav aria-label="Main">
          <a className="wide" href="#own-server" data-testid="nav_own_server">Your server</a>
          <a className="wide" href="#data" data-testid="nav_data">Your data</a>
          <a className="github" href={SOURCE} aria-label="inbeat on GitHub" data-testid="nav_source"><GitHub /></a>
        </nav>
      </header>

      <main id="main">
        <section className="wrap hero">
          <div>
            <h1>Your Apple Health, in the agent you already use.</h1>
            <p className="lead">inbeat lets Claude, ChatGPT or any MCP agent read the Health data you choose, and send workouts to your Apple Watch.</p>
            <p className="actions">
              <a className="button" href={APP_STORE} data-testid="hero_app_store">Get it on the App Store</a>
              <a className="button quiet" href={GUIDE} data-testid="hero_own_server">Run your server</a>
            </p>
            <p className="note" data-testid="release_status">For iPhone, with your own server or any hosted one. Open source, in early development.</p>
          </div>
          <figure className="chat" aria-label="Example conversation with an agent">
            <p className="you">How did my easy runs go this month?</p>
            <p className="agent"><small>Read your workouts</small>Same pace as last month, with your heart rate 4 beats lower. You are getting fitter.</p>
            <p className="you">Nice. Give me intervals for Thursday.</p>
            <div className="agent"><small>Sent a workout</small>6 × 800 m with 2 minutes easy between. It is on its way to your watch.
              <Intervals />
            </div>
            <figcaption>An example. The answers come from your agent.</figcaption>
          </figure>
        </section>

        <Agents />

        <section className="wrap feature">
          <div>
            <h2>From chat to wrist</h2>
            <p>Agree on a session with your agent and it sends the whole structure: warm-up, intervals, recoveries, target pace or heart rate. Start it from the Workout app on your watch.</p>
            <p>Your phone passes it on at its next sync, or right away when you open inbeat.</p>
          </div>
          <div className="phone"><Themed name="workout" type="jpg" alt="A 6 × 800 m workout from Claude in the inbeat app, with each step listed" width={720} height={1565} /></div>
        </section>

        <section className="wrap feature flip">
          <div>
            <h2>A morning report, your way</h2>
            <p>When your night has synced, inbeat tells you. Tap the notification and your question opens in Claude, ChatGPT, Vibe, Perplexity or Grok.</p>
            <p>You write the question once. Ask for one line, a full comparison with last month, or whether today should be a rest day.</p>
          </div>
          <div className="phone"><Themed name="report" type="jpg" alt="The morning report screen, with a choice of agent and a question to edit" width={720} height={1565} /></div>
        </section>

        <section className="wrap own" id="own-server">
          <div>
            <h2>Your data, on your server</h2>
            <p>There is no inbeat cloud. You run one small container with a SQLite file, enter its address in the app, and your Health data is stored only on your phone and your machine.</p>
            <p>You need Docker and a domain. <a href={GUIDE} data-testid="own_guide">The guide</a> covers https, home servers without open ports, backups and updates.</p>
            <p>Someone you trust already hosts an inbeat server? Enter its URL in the app, with the sign-in code they give you.</p>
          </div>
          <pre tabIndex={0} aria-label="Commands to start the server"><code>{START}</code></pre>
        </section>

        <section className="wrap" id="data">
          <h2>You decide what is shared</h2>
          <dl>
            <div><dt>Pick each kind of data</dt><dd>Workouts, sleep, heart rate, HRV, wrist temperature, blood oxygen, steps, weight and more. Turn one off and it is deleted from the server.</dd></div>
            <div><dt>Approve each agent</dt><dd>Let it read only, or also send workouts. Remove it and it loses access at once.</dd></div>
            <div><dt>Know who can see it</dt><dd>Whoever runs the server can read what is stored there, and what your agent reads goes to the company behind that agent.</dd></div>
            <div><dt>Leave whenever you like</dt><dd>Deleting your account deletes your data from the server. Apple Health keeps the original.</dd></div>
          </dl>
        </section>

        <section className="wrap end">
          <h2>Small on purpose</h2>
          <p>No scores, no dashboards, no coach. Your agent does the thinking, inbeat gives it access. If you want to make that better, come and build it with us.</p>
          <p className="actions"><a className="button" href={SOURCE} data-testid="end_source">Get the source</a></p>
        </section>
      </main>

      <Footer />
    </>
  );
}

function Intervals() {
  const steps = ['steady', ...Array.from({ length: 6 }, () => ['hard', 'easy']).flat(), 'steady'];
  return (
    <div className="bars" role="img" aria-label="Warm-up, six hard intervals with recoveries, cool-down">
      {steps.map((effort, i) => <i key={i} className={effort} />)}
    </div>
  );
}

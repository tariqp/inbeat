<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/logo-light.svg">
    <img src="assets/logo.svg" alt="inbeat" width="300">
  </picture>
</h1>

<p align="center"><strong>Your Apple Health data in your own AI agent, and your agent's workouts on your Apple Watch.</strong></p>

inbeat is a small open-source bridge between Apple Health and the AI agent you already use: Claude, ChatGPT, Mistral Vibe, Perplexity, Grok, or anything else that speaks [MCP](https://modelcontextprotocol.io). It does two things:

- **Read.** Your agent can look up the Health data you choose to share (workouts, heart rate, sleep and so on) and analyze it however you ask.
- **Send to watch.** When your agent proposes a session, it can send it to your Apple Watch as a structured workout, ready to start from the Workout app.

That is the whole product. inbeat has no coach, no scores and no dashboards of its own. Your agent does the thinking; inbeat gives it access.

**[Get inbeat on the App Store](https://apps.apple.com/us/app/inbeat-health-for-agents/id6850642113)**, then [run your server](#run-your-server) or use one that someone hosts for you. Just enter its URL in the app.

> **Status: early development.** Expect things to change between versions.

## What it is for

An example of the kind of conversation inbeat is built for:

> **You:** How did my easy runs this month compare with last month?
>
> **Agent:** *(reads your runs from Apple Health)* Your easy pace is about the same, but your average heart rate at that pace is down 4 bpm.
>
> **You:** Nice. Give me an interval session for Thursday.
>
> **Agent:** 10 min warm-up, then 6 × 800 m at 4:10/km with a 2 min easy jog between, and a 10 min cool-down. Want it on your watch?
>
> **You:** Yes.
>
> **Agent:** *(sends the workout)* Done. It will be in the Workout app on your watch on Thursday.

## How it works

```
Apple Health ──▶ iPhone app ──▶ server ──▶ your agent, over MCP
Apple Watch  ◀── iPhone app ◀── server ◀── your agent
```

| Folder | What it is |
| --- | --- |
| `apps/server` | Express and the MCP SDK in one small process, with SQLite or Postgres. No build step. |
| `apps/ios` | SwiftUI app: reads Apple Health, schedules workouts with [WorkoutKit](https://developer.apple.com/documentation/workoutkit). |
| `apps/site` | The website: Next.js, exported as static files. |

The server keeps a copy of what you share because agents ask when your phone is asleep. The phone syncs when you open the app and when Health wakes it in the background, so a workout can take a while to reach the watch. Opening the app sends it at once.

### Reports

An agent only answers when asked; a server cannot wake it over MCP. So the phone does the asking. The app notifies you when your night or a workout has synced, or on the days you choose, and a tap opens Claude, ChatGPT, Vibe, Perplexity or Grok with your question. Under **Reports** you can change the three you start with and add your own.

To get a report without tapping, schedule a task in an agent that supports it. `get_overview` tells the agent whether last night has arrived (`last_night_ready`).

### Tools your agent gets

| Tool | |
| --- | --- |
| `get_overview` | What is shared, and how fresh it is |
| `get_workouts` | Completed workouts |
| `get_workout` | One workout from start to end: heart rate and, for runs, pace, power and cadence |
| `get_training_summary` | Workouts added up per sport and week, with time in heart rate zones |
| `get_sleep` | Nights, by stage |
| `get_metric` | Heart rate, resting heart rate, HRV, heart rate recovery, respiratory rate, wrist temperature, blood oxygen, VO₂ max, weight, body fat, steps, distance, flights climbed, active energy, exercise time, time in daylight |
| `send_workout` | Send a structured workout to the watch |
| `get_sent_workouts`, `cancel_workout` | See and take back what was sent |

## Run your server

inbeat has no hosted service of its own. The app asks for the address of a server, and your data goes there and nowhere else until you approve an agent.

The app works with any hosted inbeat server: enter its URL and the sign-in code you get from whoever runs it. They can read the data you share, so choose someone you trust.

To run your own, you need Docker and a domain. **[The self-hosting guide](docs/self-hosting.md)** goes through all of it: https, the iPhone app, settings, backups and updates.

The server keeps everything in one SQLite file. For many users or several instances it can use Postgres instead.

`npx nx test:load inbeat-server` measures either one with 10,000 accounts, 1,000 of them with 90 days of heart rate and sleep. On a laptop, at 200 requests a second, 95% of requests took under 12 ms on SQLite and under 25 ms on Postgres. Plan for about 2 MB per user.

## Connect an agent

1. In the app open **Connect an agent** and copy the address, which ends in `/mcp`.
2. Add it as a custom connector in your agent.
3. On the page that opens, enter the code from the app and choose whether the agent may send workouts.

## What inbeat is not

- **Not a coach.** It contains no training logic. Plans and advice come from your agent.
- **Not a dashboard.** There are no charts, scores or streaks in the app.
- **Not tied to one AI.** Any MCP-capable agent can use it.

## Your data

- You choose each kind of data in the app. Turning one off deletes it from the server.
- Each agent is approved separately, can be read only, and loses access the moment you remove it.
- Deleting your account deletes everything on the server. Apple Health keeps the original.
- Data is not encrypted inside the database, so whoever runs the server can read it.
- What an agent reads goes to the company behind that agent.

## Run the tests

You need Node 24.

```bash
npm install
npm run check                # types, server tests and website build
npx nx test inbeat-server    # only the server tests
```

The server tests use SQLite in memory. [CONTRIBUTING.md](CONTRIBUTING.md#server) shows how to run them on Postgres. The website has no tests of its own.

The iPhone app's tests need a Mac with Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and an iPhone 17 simulator:

```bash
cd apps/ios
xcodegen generate
xcodebuild test -project Inbeat.xcodeproj -scheme Inbeat -destination 'platform=iOS Simulator,name=iPhone 17' CODE_SIGN_IDENTITY=-
```

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). inbeat stays small on purpose: ideas that make agents better at reading or sending are welcome, scores and dashboards are not.

## License

[MIT](LICENSE)

The Claude, ChatGPT, Mistral, Perplexity and Grok logos in the app and on the website belong to Anthropic, OpenAI, Mistral AI, Perplexity and xAI and are not covered by it. They only show which agent is connected or can be used; inbeat is not affiliated with any of them.

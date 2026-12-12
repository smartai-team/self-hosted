# Smart AI Teams

Smart AI Teams brings agent chat, app building, image generation, and multi-step Factories into one workspace. This private development snapshot contains shared feature modules. The business installer and workspace application are still in development.

## Work on the shared modules

Use Node.js 24 and run these commands from a clean checkout.

```sh
npm ci --ignore-scripts
npm run build
npm test
```

The package builds to `dist/`. The modules under `packages/workspace/` implement chat ordering, Build file writes, Imagine image generation, Factory execution, and OpenClaw session handling. Cloud imports reviewed revisions of these modules and supplies its own storage, identity, and billing integrations.

## Licensing

The [Smart AI Teams Community License](LICENSE.md) permits free internal business use and paid consulting on client-controlled infrastructure. Selling hosted access requires a commercial agreement. Smart AI Teams uses [OpenClaw](https://github.com/openclaw/openclaw) for agent execution. Its MIT license and attribution are in [third-party notices](THIRD_PARTY_NOTICES.md).

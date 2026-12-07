<p align="center"><img src="branding/logo.png" width="560" alt="NutriPlan"></p>

# NutriPlan

iOS app for home nutrition and grocery shopping at Tesco in Czechia: food diary, recipes, weekly meal plan and a shopping list rounded to whole packs, with prices. Runs on its own or as a module of the [Pocket](https://github.com/maksym-hrytsenko/pocket) hub.

[Українська версія](README.uk.md)

## Features

- **Food diary:** log a meal by photo, text, dictation, barcode, product or recipe portion. Gauges show energy, nutrients and fluids against EFSA and WHO norms.
- **Weekly plan:** choose meals and get one combined shopping list.
- **Recipes:** import from a photo or screenshot, or enter by hand; ingredients link to real products.
- **Products and orders:** catalog with pack sizes, prices and nutrition, CSV import and export, order history with repeat purchase.

All nutrition figures are estimates, not medical advice.

## How AI is used

| Feature | Integration |
|---|---|
| Meal from a photo or text | Claude returns JSON that follows a schema: up to three variants with probabilities, weight ranges and nutrients per 100 g |
| Model choice | Claude Haiku answers first; an uncertain result can go to a stronger model |
| Recipe import | Claude, or on-device text recognition |
| Order review | Claude assesses the overall diet across selected orders |

- **Cost:** photos are resized, answers are cached on the device, and spending has a daily limit.
- **Privacy:** a meal estimate sends only the photo and the text, never the health profile.
- **Testing:** requests and parsing are tested without real API calls; a mock AI mode runs in the simulator.

## Tech stack

Swift, SwiftUI, Claude API (vision, structured outputs), XcodeGen.

## Run it

Requires Xcode 26, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and [`pocket-kit`](https://github.com/maksym-hrytsenko/pocket-kit) in `../pocket-kit`.

```bash
make test                               # tests on the simulator
make app ARGS="-nutriplanSeedDemo YES"  # standalone app with demo data
make device                             # standalone app on an iPhone
```

For AI features, put `ANTHROPIC_API_KEY=…` in `.env` (git-ignored) and run `make key`. The key is embedded in the build, so use such builds only on your own device.

Documentation (in Ukrainian): [nutrition and norms](docs/NUTRITION.md), [features](docs/FEATURES.md), [architecture](docs/ARCHITECTURE.md), [data model](docs/DATA_MODEL.md).

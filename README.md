# Lucid Gravity Companion (`noahric.dev/lucid`)

A mobile-first PWA and stateless REST/gRPC gateway for Lucid Gravity (and Lucid Air) vehicles.

## Features

- **Real-World Estimated Range in Miles**: Reads `rangeProjection.estimatedRange` (converting km to miles, with instant `mi`/`km` toggle) alongside EPA rated range, full 100% projected range, implied `mi/kWh`, and cold-soak unavailable range.
- **Battery Health & Pack Telemetry**: Live usable kWh vs. reported pack capacity kWh, min/max cell temperatures, BMU firmware, cell/pack type, and DC fast-charging battery preconditioning.
- **Charging Cockpit**: Live kW & mi/hr rate, target charge limit slider, AC amperage limit, start/stop charging, charging schedule editor, local range/capacity snapshot logger with trend chart + CSV export, and Charge Detail Records (CDRs).
- **Climate & Cabin Comfort**: Target cabin temperature preconditioning & Keep Climate, Max A/C, Defrost, Creature Comfort (Pet Mode), 3-level heated steering wheel, and front/rear seat heating & ventilation.
- **Gravity Air Suspension, Security & Navigation**: 5-level Ride Height control, all-window vent/close, Keyless Driving toggle, Halo/Sentry controls & inactive-reason diagnostics, parked GPS links, and Send Destination to Car Nav (`ShareTrip`).
- **Raw Telemetry Inspector**: Searchable, PII-redacted JSON payload viewer highlighting `rangeProjection`, plus OTA version history and release notes / recall document links.

## Architecture

- **Frontend (`public/`)**: Static PWA hosted on GitHub Pages at `https://noahric.dev/lucid/`.
- **Backend (`server.js`, `lucidClient.js`, `proto/`)**: Stateless Node.js Express + `@grpc/grpc-js` proxy hosted on Google Cloud Run (`us-east1`), forwarding credentials/tokens over TLS directly to Lucid's mobile gateway without storing passwords server-side.

const json = { 'application/json': { schema: { type: 'object', additionalProperties: true } } };
const accountParameter = {
  name: 'accountId', in: 'path', required: true,
  schema: { type: 'string' }, description: 'Quantivita account identifier.',
};

const progressaResponses = {
  200: { description: "The signed-in user's own data", content: json },
  401: { description: 'Not signed in', content: json },
  503: { description: 'Not available on this server, or the sign-in could not be checked', content: json },
};

const subscription = {
  type: 'object', required: ['isPro', 'tier', 'provider', 'billingPeriod', 'currentPeriodEnd', 'willRenew'],
  properties: {
    isPro: { type: 'boolean' },
    tier: { type: 'string', enum: ['free', 'pro'] },
    provider: { type: ['string', 'null'], enum: ['apple', 'manual', null] },
    billingPeriod: { type: ['string', 'null'], enum: ['monthly', 'yearly', null] },
    currentPeriodEnd: { type: ['string', 'null'], format: 'date-time', description: 'The next payment when it renews, otherwise the end of access.' },
    willRenew: { type: ['boolean', 'null'], description: 'null: Apple has not told the server yet.' },
  },
};
const subscriptionResponses = {
  ...progressaResponses,
  200: { description: 'The subscription of the signed-in user', content: { 'application/json': { schema: subscription } } },
  500: { description: 'The subscription could not be loaded or stored', content: json },
};

const operation = (summary, { auth = true, parameters = [], requestBody, responses } = {}) => ({
  summary,
  ...(auth ? { security: [{ bearerAuth: [] }] } : {}),
  ...(parameters.length ? { parameters } : {}),
  ...(requestBody ? { requestBody: { required: true, content: { 'application/json': { schema: requestBody } } } } : {}),
  responses: responses || { 200: { description: 'Successful response', content: json } },
});

export function openapiDocument(baseUrl) {
  return {
    openapi: '3.1.0',
    info: {
      title: 'Quantivita API',
      version: '0.4.0',
      description: 'REST and MCP endpoints for syncing and retrieving Quantivita health data.',
    },
    servers: [{ url: baseUrl }],
    tags: [
      { name: 'System' }, { name: 'Accounts' }, { name: 'Health' },
      { name: 'Workouts' }, { name: 'Progressa' }, { name: 'Subscriptions' }, { name: 'Strava' }, { name: 'MCP' },
    ],
    paths: {
      '/healthz': { get: { ...operation('Health check', { auth: false }), tags: ['System'] } },
      '/mcp': {
        post: { ...operation('Send an MCP JSON-RPC request'), tags: ['MCP'] },
        get: { ...operation('Open an MCP stream'), tags: ['MCP'] },
        delete: { ...operation('Close an MCP session'), tags: ['MCP'] },
      },
      '/api/auth/config': { get: { ...operation('Get public authentication configuration', { auth: false }), tags: ['Accounts'] } },
      '/api/auth/shared-signin': { get: { ...operation('Get the shared Quantivita/Progressa sign-in configuration', { auth: false }), tags: ['Accounts'] } },
      '/api/users/{accountId}/identity': {
        get: { ...operation('Get the shared-account user this account is bound to'), tags: ['Accounts'] },
        post: {
          ...operation('Bind this account to the shared Supabase user', {
            requestBody: { type: 'object', required: ['accessToken'], properties: { accessToken: { type: 'string', writeOnly: true } } },
            responses: { 200: { description: 'Bound', content: json }, 409: { description: 'Bound elsewhere or Apple ID mismatch', content: json }, 503: { description: 'Shared sign-in disabled', content: json } },
          }),
          tags: ['Accounts'],
        },
      },
      '/api/users/{accountId}/identity/merge': {
        post: {
          ...operation('Merge a fresh Apple sign-in into an existing Progressa account', {
            requestBody: {
              type: 'object', required: ['accessToken', 'targetAccessToken'],
              properties: { accessToken: { type: 'string', writeOnly: true }, targetAccessToken: { type: 'string', writeOnly: true } },
            },
            responses: { 200: { description: 'Merged', content: json }, 409: { description: 'Not mergeable', content: json }, 503: { description: 'Shared sign-in disabled', content: json } },
          }),
          tags: ['Accounts'],
        },
      },
      '/api/progressa/account': {
        delete: {
          ...operation('Delete the signed-in Progressa user with all data in Progressa and Quantivita (bearer: Supabase access token)', { responses: progressaResponses }),
          tags: ['Account'],
        },
      },
      '/api/progressa/subscription': {
        get: { ...operation('Get the Progressa Pro subscription of the signed-in user (bearer: Supabase access token)', { responses: subscriptionResponses }), tags: ['Subscriptions'] },
        post: {
          ...operation('Present an App Store purchase of Progressa Pro (StoreKit 2 signed transaction)', {
            requestBody: { type: 'object', required: ['signedTransaction'], properties: { signedTransaction: { type: 'string', description: 'Transaction.jwsRepresentation' } } },
            responses: {
              ...subscriptionResponses,
              400: { description: 'invalid_transaction or unsupported_product', content: json },
              409: { description: 'transaction_other_user, transaction_expired or transaction_revoked', content: json },
              429: { description: 'too_many_requests', content: json },
            },
          }),
          tags: ['Subscriptions'],
        },
      },
      '/api/apple/app-store-notifications': {
        post: {
          ...operation('Receive App Store Server Notifications V2; only accepted when signed by Apple', {
            auth: false,
            requestBody: { type: 'object', required: ['signedPayload'], properties: { signedPayload: { type: 'string' } } },
            responses: {
              200: { description: 'Received, also when there is nothing to do', content: json },
              400: { description: 'Not signed by Apple for this app', content: json },
              429: { description: 'too_many_requests', content: json },
              500: { description: 'Could not be stored; Apple sends it again', content: json },
              503: { description: 'Could not be checked or not available on this server; Apple sends it again', content: json },
            },
          }),
          tags: ['Subscriptions'],
        },
      },
      '/api/progressa/training-plans': {
        get: { ...operation('Get the training plans of the signed-in Progressa user (bearer: Supabase access token)', { responses: progressaResponses }), tags: ['Training plans'] },
        put: {
          ...operation('Apply the plan changes made in Progressa; plans changed elsewhere are returned in conflicts', {
            requestBody: {
              type: 'object',
              properties: {
                plans: { type: 'array', items: { type: 'object', additionalProperties: true } },
                deletedPlanIds: { type: 'array', items: { type: 'string' } },
                assistantMaySchedule: { type: 'boolean' },
                sessions: {
                  type: 'object',
                  properties: {
                    added: { type: 'array', items: { type: 'object', additionalProperties: true } },
                    updated: { type: 'array', items: { type: 'object', additionalProperties: true } },
                    removedIds: { type: 'array', items: { type: 'string' } },
                  },
                },
                templates: {
                  type: 'object',
                  properties: {
                    added: { type: 'array', items: { type: 'object', additionalProperties: true } },
                    removedIds: { type: 'array', items: { type: 'string' } },
                  },
                },
              },
            },
            responses: progressaResponses,
          }),
          tags: ['Training plans'],
        },
      },
      ...Object.fromEntries(['accept', 'dismiss', 'undo'].map((action) => [`/api/progressa/training-plans/proposals/{proposalId}/${action}`, {
        post: {
          ...operation(`${action[0].toUpperCase()}${action.slice(1)} a plan proposal as the signed-in Progressa user`, {
            parameters: [{ name: 'proposalId', in: 'path', required: true, schema: { type: 'string' } }], responses: progressaResponses,
          }),
          tags: ['Training plans'],
        },
      }])),
      '/api/progressa/strength-history': {
        get: {
          ...operation('Get the strength workouts of the signed-in Progressa user, newest first (at most 200)', {
            parameters: [{ name: 'from', in: 'query', schema: { type: 'string', format: 'date-time' } }], responses: progressaResponses,
          }),
          tags: ['Training statistics'],
        },
      },
      '/api/progressa/progress-index': {
        get: {
          ...operation('Get the Progress Index of the signed-in Progressa user', {
            parameters: ['from', 'to'].map((name) => ({ name, in: 'query', schema: { type: 'string', format: 'date' } })), responses: progressaResponses,
          }),
          tags: ['Training statistics'],
        },
      },
      '/api/progressa/training-progress': {
        get: { ...operation('Get the weekly goals calendar of the signed-in Progressa user', { responses: progressaResponses }), tags: ['Training statistics'] },
      },
      '/api/progressa/performance': {
        get: { ...operation('Get power bests, FTP and combined workouts of the signed-in Progressa user', { responses: progressaResponses }), tags: ['Training statistics'] },
      },
      '/api/progressa/performance/strava': {
        post: {
          ...operation('Match up to 10 Apple Health workouts of the signed-in Progressa user with their Strava activity', {
            requestBody: {
              type: 'object',
              properties: { workouts: { type: 'array', maxItems: 10, items: { type: 'object', properties: { healthKitId: { type: 'string' }, startTime: { type: 'string' }, elapsedSeconds: { type: 'number' } } } } },
            },
            responses: progressaResponses,
          }),
          tags: ['Training statistics'],
        },
      },
      '/api/me/session': { get: { ...operation('Get the browser session', { auth: false }), tags: ['Accounts'] } },
      '/api/logout': { post: { ...operation('Clear the browser session', { auth: false }), tags: ['Accounts'] } },
      '/api/accounts/register': {
        post: {
          ...operation('Register or refresh a native account', {
            auth: false,
            requestBody: {
              type: 'object', required: ['accountId', 'syncToken'],
              properties: {
                accountId: { type: 'string' }, syncToken: { type: 'string', writeOnly: true },
                appleLinked: { type: 'boolean' },
              },
            },
            responses: { 202: { description: 'Account registered', content: json }, 409: { description: 'Token conflict', content: json } },
          }),
          tags: ['Accounts'],
        },
      },
      '/api/accounts/login': {
        post: {
          ...operation('Create a browser session', {
            auth: false,
            requestBody: {
              type: 'object', required: ['accountId', 'syncToken'],
              properties: { accountId: { type: 'string' }, syncToken: { type: 'string', writeOnly: true } },
            },
          }),
          tags: ['Accounts'],
        },
      },
      '/api/users/{accountId}': {
        delete: { ...operation('Delete an account and its data', { parameters: [accountParameter], responses: { 204: { description: 'Deleted' } } }), tags: ['Accounts'] },
      },
      '/api/users/{accountId}/health': {
        get: { ...operation('Get all stored health data', { parameters: [accountParameter] }), tags: ['Health'] },
      },
      '/api/users/{accountId}/summary': {
        get: { ...operation('Get a health summary', { parameters: [accountParameter] }), tags: ['Health'] },
      },
      '/api/users/{accountId}/health/debug/daily': {
        get: {
          ...operation('Get scoring diagnostics for a day', {
            parameters: [accountParameter, { name: 'date', in: 'query', schema: { type: 'string', format: 'date' } }],
          }),
          tags: ['Health'],
        },
      },
      '/api/users/{accountId}/workouts': {
        get: {
          ...operation('Get workouts (last 30 days by default)', {
            parameters: [
              accountParameter,
              { name: 'from', in: 'query', schema: { type: 'string', format: 'date-time' } },
              { name: 'to', in: 'query', schema: { type: 'string', format: 'date-time' } },
              { name: 'all', in: 'query', schema: { type: 'boolean', default: false } },
            ],
            responses: { 200: { description: 'Workout list', content: { 'application/json': { schema: { type: 'array', items: { $ref: '#/components/schemas/Workout' } } } } } },
          }),
          tags: ['Workouts'],
        },
      },
      '/api/users/{accountId}/workout-merges': {
        get: { ...operation('Get canonical combinations and hidden source IDs', { parameters: [accountParameter] }), tags: ['Workouts'] },
        post: { ...operation('Confirm an in-app combination (idempotent)', { parameters: [accountParameter], requestBody: { $ref: '#/components/schemas/MergeRequest' } }), tags: ['Workouts'] },
      },
      '/api/users/{accountId}/workout-merges/preview': {
        post: { ...operation('Preview totals, sources and overlap before combining', { parameters: [accountParameter], requestBody: { $ref: '#/components/schemas/MergeRequest' } }), tags: ['Workouts'] },
      },
      '/api/users/{accountId}/workout-merges/{mergeId}/undo': {
        post: { ...operation('Restore original activities (idempotent)', { parameters: [accountParameter, {name: 'mergeId', in: 'path', required: true, schema: {type: 'string'}}] }), tags: ['Workouts'] },
      },
      '/api/users/{accountId}/ingest': {
        post: {
          ...operation('Ingest health data and workouts', {
            parameters: [accountParameter], requestBody: { $ref: '#/components/schemas/IngestRequest' },
            responses: { 202: { description: 'Data accepted', content: json } },
          }),
          tags: ['Health'],
        },
      },
      '/api/users/{accountId}/healthkit/workouts': {
        post: {
          ...operation('Store HealthKit workout changes (new/updated workouts and deleted ids) right away; enrichment runs afterwards', {
            parameters: [accountParameter],
            requestBody: { type: 'object', properties: {
              upserts: { type: 'array', maxItems: 500, items: { type: 'object' } },
              deletedIds: { type: 'array', maxItems: 5000, items: { type: 'string' } },
              trigger: { type: 'string', description: 'observer | foreground | refresh | bg-refresh | unlock | watch' },
              observedAt: { type: 'string', format: 'date-time', description: 'When the app saw the change (for latency logging).' },
            } },
            responses: { 202: { description: 'Changes stored', content: json } },
          }),
          tags: ['Health'],
        },
      },
      '/api/users/{accountId}/healthkit/sync-status': {
        get: { ...operation('Per-workout Health/Strava/Progressa status and last Health sync time', { parameters: [accountParameter, { name: 'days', in: 'query', schema: { type: 'integer', minimum: 1, maximum: 90, default: 14 } }] }), tags: ['Health'] },
      },
      '/api/users/{accountId}/settings/heart-rate': {
        get: { ...operation('Get heart-rate zone settings (effective, with estimates)', { parameters: [accountParameter] }), tags: ['Health'] },
        put: { ...operation('Set max HR, lactate threshold HR and easy ceiling (bpm, or null to clear)', { parameters: [accountParameter], requestBody: { type: 'object', properties: { maxHeartRate: { type: ['integer', 'null'] }, lactateThresholdHeartRate: { type: ['integer', 'null'] }, easyCeilingBpm: { type: ['integer', 'null'] } }, additionalProperties: false } }), tags: ['Health'] },
      },
      '/api/users/{accountId}/export.csv': {
        get: { ...operation('Export account data as CSV', { parameters: [accountParameter] }), tags: ['Health'] },
      },
      '/api/users/{accountId}/integrations/progressa': {
        get: { ...operation('Get Progressa connection status', { parameters: [accountParameter] }), tags: ['Progressa'] },
        delete: { ...operation('Disconnect Progressa', { parameters: [accountParameter] }), tags: ['Progressa'] },
      },
      '/api/users/{accountId}/integrations/progressa/connect': {
        post: { ...operation('Connect Progressa with tokens', { parameters: [accountParameter], requestBody: { type: 'object', additionalProperties: true } }), tags: ['Progressa'] },
      },
      '/api/users/{accountId}/integrations/progressa/exchange': {
        post: { ...operation('Exchange a Progressa authorization code', { parameters: [accountParameter], requestBody: { type: 'object', required: ['code'], properties: { code: { type: 'string' } } } }), tags: ['Progressa'] },
      },
      '/api/users/{accountId}/integrations/progressa/workouts': {
        get: { ...operation('Sync linked Progressa workouts', { parameters: [accountParameter] }), tags: ['Progressa', 'Workouts'] },
      },
      '/api/users/{accountId}/integrations/strava': {
        get: { ...operation('Get Strava connection status', { parameters: [accountParameter] }), tags: ['Strava'] },
        delete: { ...operation('Disconnect Strava', { parameters: [accountParameter] }), tags: ['Strava'] },
      },
      '/api/users/{accountId}/integrations/strava/authorize-url': {
        get: { ...operation('Create a Strava authorization URL', { parameters: [accountParameter, { name: 'state', in: 'query', required: true, schema: { type: 'string' } }] }), tags: ['Strava'] },
      },
      '/api/users/{accountId}/integrations/strava/exchange': {
        post: { ...operation('Exchange a Strava authorization code', { parameters: [accountParameter], requestBody: { type: 'object', additionalProperties: true } }), tags: ['Strava'] },
      },
    },
    components: {
      securitySchemes: { bearerAuth: { type: 'http', scheme: 'bearer' } },
      schemas: {
        MergeRequest: { type: 'object', required: ['workoutIds'], properties: {
          workoutIds: {type: 'array', minItems: 2, maxItems: 100, uniqueItems: true, items: {type: 'string'}},
          strategy: {type: 'string', enum: ['concatenate','time_only','duplicate'], default: 'concatenate', description: 'duplicate keeps the first selected source; time_only leaves overlapping distance, energy and averages unknown.'},
        } },
        Workout: {
          type: 'object', required: ['id', 'title', 'startTime'],
          properties: {
            id: { type: 'string' }, source: { type: 'string' }, title: { type: 'string' },
            startTime: { type: 'string', format: 'date-time' }, durationMinutes: { type: 'number' },
            energyKcal: { type: ['number', 'null'] }, distanceMeters: { type: ['number', 'null'] },
            avgPowerWatts: {type: ['number','null']}, maxPowerWatts: {type: ['number','null']}, normalizedPowerWatts: {type: ['number','null']},
            avgCadenceRpm: {type: ['number','null']}, maxCadenceRpm: {type: ['number','null']},
            averageHeartRate: {type: ['number','null']}, maxHeartRate: {type: ['number','null']},
            // Apple Health running and swimming fields; all optional, older app builds send none.
            runningSpeedMetersPerSecond: {type: ['number','null']}, maxRunningSpeedMetersPerSecond: {type: ['number','null']},
            cadenceStepsPerMinute: {type: ['number','null']}, runningPowerWatts: {type: ['number','null']}, maxRunningPowerWatts: {type: ['number','null']},
            runningStrideLengthMeters: {type: ['number','null']}, runningGroundContactTimeMilliseconds: {type: ['number','null']},
            runningVerticalOscillationMeters: {type: ['number','null']},
            runningPowerSamples: {type: 'array', items: {type: 'object', additionalProperties: true}},
            swimmingDistanceMeters: {type: ['number','null']}, swimmingStrokeCount: {type: ['number','null']},
            swimmingLocationType: {type: ['string','null'], enum: ['pool', 'openWater', null]}, swimmingLapLengthMeters: {type: ['number','null']},
            swimLaps: {type: 'array', description: 'One row per length (Apple Watch lap event).', items: {type: 'object', properties: {
              startTime: {type: 'string', format: 'date-time'}, endTime: {type: 'string', format: 'date-time'}, durationSeconds: {type: 'number'},
              strokeStyle: {type: ['string','null']}, strokeCount: {type: ['number','null']},
            }}},
            provider: {type: ['string','null']}, importedVia: {type: ['string','null']}, externalWorkoutId: {type: ['string','null']},
            merge: {type: ['object','null'], additionalProperties: true},
          },
          additionalProperties: true,
        },
        IngestRequest: {
          type: 'object', required: ['workouts'],
          properties: {
            profile: { type: 'object', additionalProperties: true },
            daily: { type: 'array', items: { type: 'object', additionalProperties: true } },
            workouts: { type: 'array', items: { $ref: '#/components/schemas/Workout' } },
          },
        },
      },
    },
  };
}

export function swaggerHtml() {
  return `<!doctype html><html><head><meta charset="utf-8"><title>Quantivita API docs</title>
<link rel="stylesheet" href="https://unpkg.com/swagger-ui-dist@5.17.14/swagger-ui.css"></head>
<body><div id="swagger-ui"></div><script src="https://unpkg.com/swagger-ui-dist@5.17.14/swagger-ui-bundle.js"></script>
<script>SwaggerUIBundle({url:'/openapi.json',dom_id:'#swagger-ui',deepLinking:true,persistAuthorization:true});</script></body></html>`;
}

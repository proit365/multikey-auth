<?php

use App\Providers\MkapDemoSecretProvider;

return [
    'database_connection' => env('MKAP_DATABASE_CONNECTION', 'mysql'),
    'master_key_provider' => env(
        'MKAP_MASTER_KEY_PROVIDER',
        MkapDemoSecretProvider::class
    ),
    'export_wrapping_key_provider' => env(
        'MKAP_EXPORT_WRAPPING_KEY_PROVIDER',
        MkapDemoSecretProvider::class
    ),
    'master_key_file' => env('MKAP_MASTER_KEY_FILE', '/run/secrets/mkap_master_key'),
    'export_wrapping_key_file' => env(
        'MKAP_EXPORT_WRAPPING_KEY_FILE',
        '/run/secrets/mkap_export_wrapping_key'
    ),
    'client_pool_provider' => null,
    'challenge_lifetime_seconds' => (int) env('MKAP_CHALLENGE_LIFETIME_SECONDS', 30),
    'maximum_challenge_body_bytes' => (int) env('MKAP_MAXIMUM_CHALLENGE_BODY_BYTES', 65_536),
    'maximum_authenticated_body_bytes' => (int) env('MKAP_MAXIMUM_AUTHENTICATED_BODY_BYTES', 1_048_576),
    'rate_limits' => [
        'driver' => env('MKAP_RATE_LIMITER_DRIVER', 'redis'),
        'challenge' => (int) env('MKAP_CHALLENGE_RATE_LIMIT', 15),
        'authenticate' => (int) env('MKAP_AUTHENTICATE_RATE_LIMIT', 30),
        'decay_seconds' => (int) env('MKAP_RATE_LIMIT_DECAY_SECONDS', 60),
    ],
    'demo_export_path' => env(
        'MKAP_DEMO_EXPORT_PATH',
        '/var/lib/mkap-exports/client-export.protected.json'
    ),
    'routes' => [
        'enabled' => true,
        'challenge_path' => 'v1/auth/challenges',
        'middleware' => ['api'],
    ],
];

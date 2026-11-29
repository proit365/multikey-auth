<?php

declare(strict_types=1);

namespace ProIT365\MultiKeyAuth\LaravelServer\RateLimiting;

use Illuminate\Support\Facades\Redis;
use ProIT365\MultiKeyAuth\Core\Server\RateLimiterInterface;

final class RedisAtomicRateLimiter implements RateLimiterInterface
{
    private const INCREMENT_SCRIPT = <<<'LUA'
local count = redis.call('INCR', KEYS[1])
if count == 1 then
    redis.call('EXPIRE', KEYS[1], ARGV[1])
end
if count > tonumber(ARGV[2]) then
    return 0
end
return 1
LUA;

    public function __construct(
        private readonly int $challengeLimit,
        private readonly int $authenticationLimit,
        private readonly int $decaySeconds
    ) {
        if ($challengeLimit < 1 || $authenticationLimit < 1 || $decaySeconds < 1) {
            throw new \InvalidArgumentException('Rate limit settings must be positive.');
        }
    }

    public function allow(string $clientIdentifier, string $operation): bool
    {
        $limit = match ($operation) {
            'challenge' => $this->challengeLimit,
            'authenticate' => $this->authenticationLimit,
            default => throw new \InvalidArgumentException('Unknown rate-limit operation.'),
        };
        $key = 'mkap:rate-limit:' . $operation . ':' . hash('sha256', $clientIdentifier);
        $result = Redis::command('eval', [
            self::INCREMENT_SCRIPT,
            1,
            $key,
            $this->decaySeconds,
            $limit,
        ]);
        if (!is_int($result) && !is_string($result)) {
            throw new \RuntimeException('Redis returned an invalid MKAP rate-limit result.');
        }

        return (int) $result === 1;
    }
}

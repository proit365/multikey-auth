<?php

declare(strict_types=1);

namespace ProIT365\MultiKeyAuth\Core\Export;

final class ExportWrappingKey
{
    public function __construct(
        private readonly string $bytes,
        public readonly int $version
    ) {
        if (strlen($bytes) !== 32) {
            throw new \InvalidArgumentException('An export wrapping key must be exactly 32 bytes.');
        }
        if ($version < 1 || $version > 0xffffffff) {
            throw new \InvalidArgumentException('Export wrapping-key version is outside the supported range.');
        }
    }

    public function bytes(): string
    {
        return $this->bytes;
    }
}

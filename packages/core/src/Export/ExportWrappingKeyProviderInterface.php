<?php

declare(strict_types=1);

namespace ProIT365\MultiKeyAuth\Core\Export;

interface ExportWrappingKeyProviderInterface
{
    public function forExport(
        string $clientId,
        string $poolId,
        int $exportVersion
    ): ExportWrappingKey;
}

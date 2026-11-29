<?php

use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\DB;

Artisan::command('mkap:demo:provision', function (): int {
    $connection = DB::connection(config('multikey-auth-server.database_connection'));
    $clientId = 'CLIENT_001';
    $poolId = 'POOL_001';
    $now = gmdate('Y-m-d H:i:s');

    if (!$connection->table('mkap_clients')->where('client_identifier', $clientId)->exists()) {
        $connection->table('mkap_clients')->insert([
            'client_identifier' => $clientId,
            'name' => 'MKAP deployment demonstration',
            'status' => 'active',
            'created_at' => $now,
            'updated_at' => $now,
        ]);
    }

    if (!$connection->table('mkap_key_pools')
        ->where('pool_identifier', $poolId)
        ->where('pool_version', 1)
        ->exists()) {
        $status = Artisan::call('mkap:pools:generate', [
            'client_id' => $clientId,
            'pool_id' => $poolId,
            '--count' => 32,
            '--selection' => 3,
            '--pool-version' => 1,
            '--force' => true,
        ]);
        if ($status !== 0) {
            $this->error('MKAP demo pool provisioning failed.');
            return 1;
        }
    }

    $exportPath = (string) config('multikey-auth-server.demo_export_path');
    if (!is_file($exportPath)) {
        $directory = dirname($exportPath);
        if (!is_dir($directory) && !mkdir($directory, 0700, true) && !is_dir($directory)) {
            $this->error('MKAP demo export storage is unavailable.');
            return 1;
        }
        $status = Artisan::call('mkap:exports:create', [
            'pool_id' => $poolId,
            '--output' => $exportPath,
            '--force' => true,
        ]);
        if ($status !== 0) {
            $this->error('MKAP demo protected-export provisioning failed.');
            return 1;
        }
    }

    $this->info('MKAP demo client, pool, and protected export are ready.');
    return 0;
})->purpose('Provision non-production MKAP demo data and a protected client export');

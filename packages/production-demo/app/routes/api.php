<?php

use Illuminate\Support\Facades\Route;

Route::match(['GET', 'POST'], '/protected', static function () {
    return response()->json([
        'authenticated' => true,
        'instance' => gethostname(),
    ]);
})->middleware('multikey.auth');

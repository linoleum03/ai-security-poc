<?php

use App\Http\Controllers\Api\MobileApiController;
use Illuminate\Support\Facades\Route;

// モバイルアプリ向けAPI（JWT Bearer）
Route::post('/mobile/login', [MobileApiController::class, 'login']); // トークン発行
Route::get('/mobile/me', [MobileApiController::class, 'me']);        // 自分の情報

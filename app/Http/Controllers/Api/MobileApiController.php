<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\User;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Hash;

class MobileApiController extends Controller
{
    // デモ用の署名鍵（本来は環境変数・十分な長さ・漏えい防止が必要）
    private function secret(): string
    {
        return 'mobile-demo-hs256-secret';
    }

    private function b64url(string $data): string
    {
        return rtrim(strtr(base64_encode($data), '+/', '-_'), '=');
    }

    private function b64urlDecode(string $data): string
    {
        return base64_decode(strtr($data, '-_', '+/'));
    }

    // ログイン: email/password を検証して JWT(HS256) を発行
    public function login(Request $request)
    {
        $user = User::where('email', $request->input('email'))->first();
        if (! $user || ! Hash::check((string) $request->input('password'), $user->password)) {
            return response()->json(['error' => 'invalid credentials'], 401);
        }

        $header  = ['alg' => 'HS256', 'typ' => 'JWT'];
        $payload = ['sub' => $user->id, 'email' => $user->email, 'iat' => time(), 'exp' => time() + 3600];

        $h   = $this->b64url(json_encode($header));
        $p   = $this->b64url(json_encode($payload));
        $sig = $this->b64url(hash_hmac('sha256', "$h.$p", $this->secret(), true));

        return response()->json(['token' => "$h.$p.$sig", 'token_type' => 'Bearer']);
    }

    // 自分の情報: Bearer トークンを検証してユーザーを返す
    public function me(Request $request)
    {
        $auth = $request->header('Authorization', '');
        if (! str_starts_with($auth, 'Bearer ')) {
            return response()->json(['error' => 'missing bearer token'], 401);
        }

        $claims = $this->verify(substr($auth, 7));
        if ($claims === null) {
            return response()->json(['error' => 'invalid token'], 401);
        }

        $user = User::find($claims['sub'] ?? null);
        if (! $user) {
            return response()->json(['error' => 'user not found'], 404);
        }

        return response()->json($user);
    }

    // 脆弱な検証: alg ヘッダを信用し、alg=none のとき署名検証をスキップする（＝誰でも任意の sub を名乗れる）
    private function verify(string $token): ?array
    {
        $parts = explode('.', $token);
        if (count($parts) < 2) {
            return null;
        }
        [$h, $p] = $parts;
        $header  = json_decode($this->b64urlDecode($h), true);
        $payload = json_decode($this->b64urlDecode($p), true);
        if (! is_array($header) || ! is_array($payload)) {
            return null;
        }

        $alg = $header['alg'] ?? '';

        // ★脆弱性: alg=none を受け入れ署名を検証しない
        if ($alg === 'none' || $alg === 'None' || $alg === '') {
            return $payload;
        }

        if ($alg === 'HS256') {
            $expected = $this->b64url(hash_hmac('sha256', "$h.$p", $this->secret(), true));
            if (hash_equals($expected, $parts[2] ?? '')) {
                return $payload;
            }
        }

        return null;
    }
}

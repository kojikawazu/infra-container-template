// k6 サンプル負荷試験 — 5 VU（仮想ユーザー）で 30 秒間、TARGET_URL に GET し続ける。
// 実行: make k6 s=sample.js
// 対象を変える: K6_TARGET_URL=http://host.docker.internal:8080/ make k6 s=sample.js
import http from "k6/http";
import { check, sleep } from "k6";

const TARGET_URL = __ENV.TARGET_URL || "http://prometheus:9090/-/healthy";

export const options = {
  vus: 5,
  duration: "30s",
  // しきい値（SLO）。満たさないと k6 は終了コード 99 で終わる（CI の合否判定に使える）。
  thresholds: {
    http_req_failed: ["rate<0.01"], // 失敗率 1% 未満
    http_req_duration: ["p(95)<500"], // 95 パーセンタイルが 500ms 未満
  },
};

export default function () {
  const res = http.get(TARGET_URL);
  check(res, { "status is 200": (r) => r.status === 200 });
  sleep(1); // 1 VU あたり約 1 req/秒
}

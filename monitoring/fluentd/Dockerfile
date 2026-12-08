# Fluentd + Loki 出力プラグイン。
# 公式の grafana/fluent-plugin-loki イメージは amd64 専用のため、マルチアーキの
# fluent/fluentd をベースにプラグインを入れて自前ビルドする（Apple Silicon でもネイティブ動作）。
# ベースイメージ・プラグインともにバージョンを固定し、再現性を担保する。
FROM fluent/fluentd:v1.20.1-debian-1.3

# gem のインストールには root が必要。終わったら公式イメージ既定の非 root ユーザーに戻す。
USER root
RUN fluent-gem install fluent-plugin-grafana-loki -v 1.3.0 --no-document
USER fluent

# llama-cpp - CUDA inference server with 5-minute idle VRAM unload
{
  apps.llama-cpp = {
    enable = false;
    scope = "system";
    module =
      { pkgs, ... }:
      let
        llamaCppCuda = pkgs.llama-cpp.override {
          cudaSupport = true;
        };
      in
      {
        nixpkgs.config.allowUnfree = true;

        environment.systemPackages = [ llamaCppCuda ];

        systemd.tmpfiles.rules = [
          "d /var/lib/models 0755 tagp users -"
          "d /var/cache/llama-cpp 0755 tagp users -"
        ];

        systemd.services.llama-server = {
          description = "llama.cpp OpenAI-compatible CUDA server";
          after = [
            "network.target"
            "nvidia-persistenced.service"
          ];
          wantedBy = [ "multi-user.target" ];

          environment = {
            CUDA_VISIBLE_DEVICES = "0";
            XDG_CACHE_HOME = "/var/cache/llama-cpp";
          };

          serviceConfig = {
            User = "tagp";
            Group = "users";
            Restart = "on-failure";
            RestartSec = 5;
            LimitMEMLOCK = "infinity";

            ExecStart = ''
              ${llamaCppCuda}/bin/llama-server \
                -m /var/lib/models/Qwen3.5-9B-Q5_K_M.gguf \
                --alias qwen3.5-9b \
                --host 127.0.0.1 \
                --port 8080 \
                -ngl 999 \
                -c 32768 \
                --parallel 1 \
                -b 2048 \
                -ub 512 \
                -fa on \
                -ctk q8_0 \
                -ctv q8_0 \
                --cache-reuse 256 \
                --sleep-idle-seconds 300 \
                --jinja
            '';
          };
        };
      };
  };
}

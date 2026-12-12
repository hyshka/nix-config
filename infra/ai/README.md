# Ollama

## Common context windows

- 8k = 8192
- 32k = 32768
- 64k = 65536
- 128k = 131072
- 256k = 262144

## Model uses

- everyday: gemma4:12b-it-qat
- coding: mimo-v2.6:9b
- commit messages and labelling: qwen3.5:2b (thinking disabled)

## VRAM control

- Ollama defaults to 4k on 12GB VRAM, always override `num_ctx` in `modelConfigs`.
- `q8_0` KV cache type greatly reduces VRAM on larger context windows.
- We can only fit one moderate model (`mimo-v2.6:9b-64k-coding`) alongside a
  small model (`qwen3.5:2b-nothink`) at the same time. More parameters or
  larger context windows means you can't fit the small model.

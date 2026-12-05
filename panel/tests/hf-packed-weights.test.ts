import { describe, expect, it } from 'vitest'
import { packedWeightFileBytes, usesPackedJangWeights } from '../src/shared/hfPackedWeights'
import { evaluateModelFit } from '../src/shared/modelMemoryFit'

const id = 'Chungulus/Qwen4-35B-A3B-Uncensored-JANG_6M'
const gib = 1024 ** 3
const shard = (index: number, size: number) => ({ type: 'file', path: `model-0000${index}-of-00002.safetensors`, size })

describe('packed JANG weight size', () => {
  it('uses complete root shards and ignores auxiliary weights', () => {
    expect(usesPackedJangWeights(id)).toBe(true)
    expect(usesPackedJangWeights('JANGQ-AI/Model-MLX-4bit')).toBe(false)
    expect(packedWeightFileBytes([
      shard(1, 22 * gib), shard(2, 22 * gib),
      { type: 'file', path: 'draft/model.safetensors', size: gib },
    ])).toBe(44 * gib)
    expect(packedWeightFileBytes([shard(1, 22 * gib)])).toBeUndefined()
  })

  it('waits for stored weight size instead of guessing from the packed model name', () => {
    const mac = { chipName: 'Apple M5 Pro', chipFamily: 'M5', chipTier: 'pro', totalRamGb: 64, gpuDefaultLimitGb: 48, gpuMaxLimitGb: 57 } as const
    expect(evaluateModelFit({ id }, mac).status).toBe('unknown')
    expect(evaluateModelFit({ id, size: '~43.7 GB' }, mac)).toMatchObject({ status: 'runs_well', estimatedNeedsGb: 47.2 })
  })
})

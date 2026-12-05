import { describe, expect, it } from 'vitest'
import { packedWeightFileBytes, needsWeightFileSize } from '../src/shared/hfPackedWeights'
import { evaluateModelFit } from '../src/shared/modelMemoryFit'

const id = 'Chungulus/Qwen4-35B-A3B-Uncensored-JANG_6M'
const gib = 1024 ** 3
const shard = (index: number, size: number) => ({ type: 'file', path: `model-0000${index}-of-00002.safetensors`, size })

describe('verified model weight size', () => {
  it('uses complete root shards and ignores auxiliary weights', () => {
    expect(needsWeightFileSize(id)).toBe(true)
    expect(needsWeightFileSize('JANGQ-AI/Model-BF16')).toBe(false)
    expect(needsWeightFileSize('owner/Model', { U32: 55_000_000_000 })).toBe(true)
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

  it.each([[4, 29.9, 32.3], [6, 42.9, 46.3], [8, 55.8, 60.3]])(
    'uses actual Qwen MLX %i-bit size for the fit estimate', (bits, size, estimate) => {
      const repoId = `benthecarman/Qwen4-35B-A3B-uncensored-MLX-${bits}bit`
      const mac = { chipName: 'Apple M5 Pro', chipFamily: 'M5', chipTier: 'pro', totalRamGb: 64, gpuDefaultLimitGb: 48, gpuMaxLimitGb: 57 } as const
      expect(needsWeightFileSize(repoId)).toBe(true)
      expect(evaluateModelFit({ id: repoId }, mac).status).toBe('unknown')
      expect(evaluateModelFit({ id: repoId, size: `~${size} GB` }, mac).estimatedNeedsGb).toBe(estimate)
    },
  )
})

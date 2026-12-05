/** Hub counts can describe logical parameters instead of stored packed words. */
export function needsWeightFileSize(repoId: string, parameters?: unknown): boolean {
  const name = repoId.slice(repoId.lastIndexOf('/') + 1)
  const namedQuantization = /(?:^|[-_])(?:jang(?:[_-]?\d|tq|h)|(?:o?q|u?int|(?:mx|nv)?fp|mxq)[2-8](?:$|[-_])|[2-8][-_]?bit(?:$|[-_]))/i
  if (namedQuantization.test(name)) return true
  return !!parameters && typeof parameters === 'object' && Object.entries(parameters).some(
    ([dtype, count]) => /^(?:U|I)32$/.test(dtype) && typeof count === 'number' && count > 0,
  )
}

/** Only use complete, standard root weight sets for memory estimates. */
export function packedWeightFileBytes(tree: unknown): number | undefined {
  if (!Array.isArray(tree)) return undefined
  const files = new Map<string, number>()
  for (const entry of tree) {
    if (entry?.type !== 'file' || typeof entry.path !== 'string') continue
    if (!/^model(?:-\d+-of-\d+)?\.safetensors$/.test(entry.path)) continue
    if (!Number.isSafeInteger(entry.size) || entry.size <= 0 || files.has(entry.path)) return undefined
    files.set(entry.path, entry.size)
  }
  if (files.size === 1 && files.has('model.safetensors')) return files.get('model.safetensors')
  if (files.size === 0 || files.has('model.safetensors')) return undefined

  const indices = new Set<number>()
  let bytes = 0
  for (const [path, size] of files) {
    const [, index, count] = /^model-(\d+)-of-(\d+)\.safetensors$/.exec(path)!
    const shard = Number(index)
    if (Number(count) !== files.size || shard < 1 || shard > files.size || indices.has(shard)) return undefined
    indices.add(shard)
    bytes += size
  }
  return Number.isSafeInteger(bytes) ? bytes : undefined
}

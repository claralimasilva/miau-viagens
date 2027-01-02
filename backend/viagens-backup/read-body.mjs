// Read exactly the declared, bounded ciphertext size. The S3 SDK may return a
// Node stream inside Deno. Prefer its native async iterator instead of
// converting it to a Web stream; keep a Web-stream fallback for other runtimes.
export async function readExactS3Body(body, expected, maxBytes) {
  if (!body || !Number.isInteger(expected) || expected < 49 || expected > maxBytes)
    throw Error('length');
  const bytes = new Uint8Array(expected);
  let offset = 0;
  const consume = value => {
    if (!(value instanceof Uint8Array) || value.byteLength > expected - offset)
      throw Error('length');
    bytes.set(value, offset);
    offset += value.byteLength;
  };
  if (typeof body[Symbol.asyncIterator] === 'function') {
    // for-await closes the iterator on an early length rejection; the SDK's
    // Node Readable then releases the response rather than buffering excess.
    try {
      for await (const chunk of body) consume(chunk);
    } catch (error) {
      if (typeof body.destroy === 'function') body.destroy();
      throw error;
    }
  } else {
    const web = typeof body.getReader === 'function' ? body : body.transformToWebStream();
    const reader = web.getReader();
    try {
      for (;;) {
        const {done, value} = await reader.read();
        if (done) break;
        consume(value);
      }
    } finally {
      await reader.cancel().catch(() => {});
    }
  }
  if (offset !== expected) throw Error('length');
  return bytes;
}

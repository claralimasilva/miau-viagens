import {test} from 'node:test';
import assert from 'node:assert/strict';
import {Readable} from 'node:stream';
import {readExactS3Body} from './read-body.mjs';
const limit=16*1024*1024;
test('S3 Node-compatible body reads all 16 MiB without Web conversion',async()=>{
  const input=new Uint8Array(limit);input[0]=77;input[limit-1]=42;
  const body=Readable.from([Buffer.from(input.subarray(0,8192)),Buffer.from(input.subarray(8192))]);
  body.transformToWebStream=()=>{throw Error('conversion is not allowed');};
  assert.deepEqual(await readExactS3Body(body,limit,limit),input);
});
test('truncated, excess and interrupted streams fail closed',async()=>{
  await assert.rejects(readExactS3Body(Readable.from([Buffer.alloc(49)]),50,limit),/length/);
  await assert.rejects(readExactS3Body(Readable.from([Buffer.alloc(51)]),50,limit),/length/);
  const broken=Readable.from((async function*(){yield Buffer.alloc(49);throw Error('interrupted');})());
  await assert.rejects(readExactS3Body(broken,50,limit),/interrupted/);
  await assert.rejects(readExactS3Body(Readable.from([Buffer.alloc(1)]),limit+1,limit),/length/);
});
test('Web reader fallback preserves bytes and rejects extra bytes',async()=>{
  const stream=length=>({transformToWebStream:()=>new ReadableStream({start(controller){controller.enqueue(new Uint8Array(length));controller.close()}})});
  assert.deepEqual(await readExactS3Body(stream(49),49,limit),new Uint8Array(49));
  await assert.rejects(readExactS3Body(stream(50),49,limit),/length/);
});

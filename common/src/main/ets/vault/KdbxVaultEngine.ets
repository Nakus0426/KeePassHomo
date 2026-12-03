import {
  Kdbx,
  KdbxBinaries,
  KdbxBinary,
  KdbxBinaryWithHash,
  KdbxCredentials,
  KdbxCustomDataMap,
  KdbxCustomIcon,
  KdbxEntry,
  KdbxError,
  KdbxGroup,
  KdbxUuid,
  ProtectedValue,
} from 'kdbxweb'
import { LogUtil } from '@pura/harmony-utils'
import {
  ItemTemplate,
  itemTemplateFrom,
  LAYOUT_TYPE_KEY,
  META_KEY_PREFIX,
  RESERVED_FIELD_NAMES,
  VaultAttachmentMeta,
  VaultCredential,
  VaultDocument,
  VaultEngine,
  VaultEntry,
  VaultEntryInput,
  VaultField,
  VaultFieldInput,
  VaultFieldType,
  VaultFormat,
  VaultGroup,
} from './VaultContracts'

const KDBX_SIGNATURE_1: number = 0x9AA2D903
const KDBX_SIGNATURE_2: number = 0xB54BFB67
const FAVORITE_KEY: string = `${META_KEY_PREFIX}Favorite`
const ARCHIVED_KEY: string = `${META_KEY_PREFIX}Archived`
// 字段类型表：{ 字段名: VaultFieldType }，仅存非 Text 项。
const FIELD_TYPES_KEY: string = `${META_KEY_PREFIX}FieldTypes`
// 条目使用自定义图标时的 IconID：KDBX 约定 IconID >= 69 才表示图标来自自定义图标池，
// 只设 entry.customIcon 而不设该值，写出的 IconID=0 会被 KeePass 忽略。
const CUSTOM_ICON_ID: number = 69

export enum VaultEngineErrorCategory {
  InvalidFile = 'invalidFile',
  InvalidCredential = 'invalidCredential',
  UnsupportedFormat = 'unsupportedFormat',
  CorruptFile = 'corruptFile'
}

export class VaultEngineError extends Error {
  readonly category: VaultEngineErrorCategory

  constructor(category: VaultEngineErrorCategory, message: string) {
    super(message)
    this.category = category
  }
}

function mapKdbxError(error: KdbxError): VaultEngineError {
  if (error.code === 'InvalidKey') {
    return new VaultEngineError(VaultEngineErrorCategory.InvalidCredential, '保险库凭据无效')
  }
  if (error.code === 'Unsupported') {
    return new VaultEngineError(VaultEngineErrorCategory.UnsupportedFormat, '保险库格式不受支持')
  }
  if (error.code === 'BadSignature') {
    return new VaultEngineError(VaultEngineErrorCategory.InvalidFile, '文件不是有效的 KDBX')
  }
  return new VaultEngineError(VaultEngineErrorCategory.CorruptFile, '保险库内容损坏')
}

function toFormat(data: ArrayBuffer): VaultFormat {
  if (data.byteLength < 12) {
    return VaultFormat.Unsupported
  }
  const view: DataView = new DataView(data)
  if (view.getUint32(0, true) !== KDBX_SIGNATURE_1 || view.getUint32(4, true) !== KDBX_SIGNATURE_2) {
    return VaultFormat.Unsupported
  }
  const major: number = view.getUint32(8, true) >>> 16
  if (major === 3) {
    return VaultFormat.Kdbx31
  }
  if (major === 4) {
    return VaultFormat.Kdbx4
  }
  return VaultFormat.Unsupported
}

function fieldValue(field: string | ProtectedValue): VaultField {
  if (field instanceof ProtectedValue) {
    return { name: '', protected: true, value: field.getText(), type: VaultFieldType.Text }
  }
  return { name: '', protected: false, value: field, type: VaultFieldType.Text }
}

function toFieldType(value: string | undefined): VaultFieldType {
  switch (value) {
    case VaultFieldType.Url:
      return VaultFieldType.Url
    case VaultFieldType.Email:
      return VaultFieldType.Email
    case VaultFieldType.Phone:
      return VaultFieldType.Phone
    case VaultFieldType.Address:
      return VaultFieldType.Address
    case VaultFieldType.Date:
      return VaultFieldType.Date
    case VaultFieldType.Password:
      return VaultFieldType.Password
    case VaultFieldType.Custom:
      return VaultFieldType.Custom
    default:
      return VaultFieldType.Text
  }
}

// 类型表缺失或损坏时按空表处理：字段值不受影响，仅类型回落到 Text。
function readFieldTypes(entry: KdbxEntry): Map<string, VaultFieldType> {
  const types: Map<string, VaultFieldType> = new Map()
  const raw: string | undefined = entry.customData?.get(FIELD_TYPES_KEY)?.value
  if (raw === undefined || raw.length === 0) {
    return types
  }
  try {
    const parsed: Record<string, string> = JSON.parse(raw) as Record<string, string>
    for (const name of Object.keys(parsed)) {
      types.set(name, toFieldType(parsed[name]))
    }
  } catch (error) {
    LogUtil.error(`条目字段类型表解析失败，uuid=${entry.uuid.id}，错误信息=${(error as Error).message}`)
  }
  return types
}

function readVisibleField(entry: KdbxEntry, name: string): string {
  const field: string | ProtectedValue | undefined = entry.fields.get(name)
  if (field === undefined || field instanceof ProtectedValue) {
    return ''
  }
  return field
}

function groupPath(group: KdbxGroup | undefined): string {
  const names: string[] = []
  let current: KdbxGroup | undefined = group
  while (current !== undefined) {
    names.unshift(current.name ?? '')
    current = current.parentGroup
  }
  return names.filter((name: string) => name.length > 0).join(' / ')
}

function sameBytes(left: ArrayBuffer, right: ArrayBuffer): boolean {
  if (left.byteLength !== right.byteLength) {
    return false
  }
  const leftBytes: Uint8Array = new Uint8Array(left)
  const rightBytes: Uint8Array = new Uint8Array(right)
  for (let index: number = 0; index < leftBytes.length; index++) {
    if (leftBytes[index] !== rightBytes[index]) {
      return false
    }
  }
  return true
}

// 附件字节在内存里是受保护值或原始 ArrayBuffer，两种形态都要能取长度与内容。
function attachmentData(binary: KdbxBinary | KdbxBinaryWithHash): ProtectedValue | ArrayBuffer {
  return KdbxBinaries.isKdbxBinaryWithHash(binary) ? binary.value : binary as KdbxBinary
}

function attachmentSize(binary: KdbxBinary | KdbxBinaryWithHash): number {
  return attachmentData(binary).byteLength
}

function mapAttachments(entry: KdbxEntry): VaultAttachmentMeta[] {
  const attachments: VaultAttachmentMeta[] = []
  entry.binaries.forEach((binary: KdbxBinary | KdbxBinaryWithHash, name: string) => {
    attachments.push({ name, size: attachmentSize(binary) })
  })
  return attachments
}

// 同条目内附件重名时加序号后缀，保证 KDBX 附件名在条目内唯一。
function uniqueAttachmentName(entry: KdbxEntry, name: string): string {
  let candidate: string = name
  let suffix: number = 2
  while (entry.binaries.has(candidate)) {
    const dot: number = name.lastIndexOf('.')
    candidate = dot > 0
      ? `${name.slice(0, dot)} ${suffix}${name.slice(dot)}`
      : `${name} ${suffix}`
    suffix++
  }
  return candidate
}

function mapEntry(entry: KdbxEntry, customIcons: Map<string, KdbxCustomIcon>): VaultEntry {
  const types: Map<string, VaultFieldType> = readFieldTypes(entry)
  const fields: VaultField[] = []
  entry.fields.forEach((field: string | ProtectedValue, name: string) => {
    const mapped: VaultField = fieldValue(field)
    mapped.name = name
    mapped.type = types.get(name) ?? VaultFieldType.Text
    fields.push(mapped)
  })
  return {
    uuid: entry.uuid.id,
    title: readVisibleField(entry, 'Title'),
    groupUuid: entry.parentGroup?.uuid.id ?? '',
    groupName: entry.parentGroup?.name ?? '',
    groupPath: groupPath(entry.parentGroup),
    fields,
    historyCount: entry.history.length,
    attachmentCount: entry.binaries.size,
    attachments: mapAttachments(entry),
    tags: entry.tags,
    favorite: entry.customData?.get(FAVORITE_KEY)?.value === 'true',
    archived: entry.customData?.get(ARCHIVED_KEY)?.value === 'true',
    template: itemTemplateFrom(entry.customData?.get(LAYOUT_TYPE_KEY)?.value),
    hasAvatar: entry.customIcon !== undefined && customIcons.has(entry.customIcon.id),
    lastModifiedAt: entry.lastModTime,
    expiresAt: entry.times.expires === true && entry.times.expiryTime !== undefined
      ? entry.times.expiryTime.getTime()
      : 0,
  }
}

function mapGroup(group: KdbxGroup, customIcons: Map<string, KdbxCustomIcon>,
  parentPath: string = ''): VaultGroup {
  const name: string = group.name === undefined ? '' : group.name
  const path: string = parentPath.length === 0 ? name : `${parentPath} / ${name}`
  const groups: VaultGroup[] = []
  group.groups.forEach((child: KdbxGroup) => groups.push(mapGroup(child, customIcons, path)))
  const entries: VaultEntry[] = []
  group.entries.forEach((entry: KdbxEntry) => entries.push(mapEntry(entry, customIcons)))
  return {
    uuid: group.uuid.id,
    name,
    path,
    groups,
    entries,
  }
}

function mapDocument(kdbx: Kdbx): VaultDocument {
  const groups: VaultGroup[] = []
  kdbx.groups.forEach((group: KdbxGroup) => groups.push(mapGroup(group, kdbx.meta.customIcons)))
  return {
    format: kdbx.versionMajor === 3 ? VaultFormat.Kdbx31 : VaultFormat.Kdbx4,
    name: kdbx.meta.name === undefined ? '' : kdbx.meta.name,
    groups,
    recycleBinUuid: kdbx.meta.recycleBinUuid?.id ?? '',
  }
}

// 空密码在 KDBX 语义中是「无密码组件」，KeePass 不会混入空串哈希；传 ProtectedValue('') 会做出打不开的库。
function credentialsOf(credential: VaultCredential): KdbxCredentials {
  const password: ProtectedValue | null =
    credential.password.length === 0 ? null : ProtectedValue.fromString(credential.password)
  return new KdbxCredentials(password, credential.keyFile)
}

export class KdbxVaultEngine implements VaultEngine {
  private readonly documents: Map<VaultDocument, Kdbx> = new Map()

  identify(data: ArrayBuffer): VaultFormat {
    return toFormat(data)
  }

  async unlock(data: ArrayBuffer, credential: VaultCredential): Promise<VaultDocument> {
    const format: VaultFormat = this.identify(data)
    if (format === VaultFormat.Unsupported) {
      if (!this.hasKdbxSignature(data)) {
        throw new VaultEngineError(VaultEngineErrorCategory.InvalidFile, '文件不是有效的 KDBX')
      }
      throw new VaultEngineError(VaultEngineErrorCategory.UnsupportedFormat, '保险库格式不受支持')
    }
    const credentials: KdbxCredentials = credentialsOf(credential)
    try {
      await credentials.ready
      const kdbx: Kdbx = await Kdbx.load(data, credentials, { preserveXml: true })
      const document: VaultDocument = mapDocument(kdbx)
      this.documents.set(document, kdbx)
      return document
    } catch (error) {
      throw mapKdbxError(error as KdbxError)
    }
  }

  async create(name: string, credential: VaultCredential): Promise<VaultDocument> {
    const credentials: KdbxCredentials = credentialsOf(credential)
    await credentials.ready
    const kdbx: Kdbx = Kdbx.create(credentials, name)
    kdbx.createDefaultGroup()
    const document: VaultDocument = mapDocument(kdbx)
    this.documents.set(document, kdbx)
    return document
  }

  createEntry(document: VaultDocument, input: VaultEntryInput): VaultEntry {
    this.requireWritable(document)
    const kdbx: Kdbx = this.getKdbx(document)
    const group: KdbxGroup | undefined = kdbx.getGroup(input.groupUuid)
    if (group === undefined) {
      throw new Error('保险库分组不存在')
    }
    const entry: KdbxEntry = kdbx.createEntry(group)
    this.writeFields(entry, input)
    this.writeLayoutType(entry, input.template)
    this.writeAvatar(entry, kdbx, input.avatar)
    const mapped: VaultEntry = mapEntry(entry, kdbx.meta.customIcons)
    const mappedGroup: VaultGroup | undefined = this.findMappedGroup(document.groups, group.uuid.id)
    if (mappedGroup === undefined) {
      throw new Error('保险库分组映射不存在')
    }
    mappedGroup.entries.push(mapped)
    return mapped
  }

  updateEntry(document: VaultDocument, entryUuid: string, input: VaultEntryInput): VaultEntry {
    this.requireWritable(document)
    const kdbx: Kdbx = this.getKdbx(document)
    const entry: KdbxEntry | undefined = this.findEntry(kdbx.groups, entryUuid)
    if (entry === undefined) {
      throw new Error('保险库条目不存在')
    }
    const targetGroup: KdbxGroup | undefined = kdbx.getGroup(input.groupUuid)
    if (targetGroup === undefined) {
      throw new Error('保险库分组不存在')
    }
    entry.pushHistory()
    if (entry.parentGroup?.uuid.id !== targetGroup.uuid.id) {
      kdbx.move(entry, targetGroup)
    }
    this.writeFields(entry, input)
    this.writeAvatar(entry, kdbx, input.avatar)
    // KDBX 语义：条目内容变化必须刷新修改时间；旧密码检测与列表排序都依赖它。
    entry.times.update()
    const mapped: VaultEntry = mapEntry(entry, kdbx.meta.customIcons)
    if (!this.replaceMappedEntry(document.groups, mapped)) {
      throw new Error('保险库条目映射不存在')
    }
    return mapped
  }

  removeEntry(document: VaultDocument, entryUuid: string): void {
    this.requireWritable(document)
    const kdbx: Kdbx = this.getKdbx(document)
    const entry: KdbxEntry | undefined = this.findEntry(kdbx.groups, entryUuid)
    if (entry === undefined) {
      throw new Error('保险库条目不存在')
    }
    kdbx.remove(entry)
    if (!this.removeMappedEntry(document.groups, entryUuid)) {
      throw new Error('保险库条目映射不存在')
    }
  }

  createGroup(document: VaultDocument, parentGroupUuid: string, name: string): VaultGroup {
    this.requireWritable(document)
    const kdbx: Kdbx = this.getKdbx(document)
    const parentGroup: KdbxGroup | undefined = kdbx.getGroup(parentGroupUuid)
    if (parentGroup === undefined) {
      throw new Error('保险库分组不存在')
    }
    const created: KdbxGroup = kdbx.createGroup(parentGroup, name)
    const mappedParent: VaultGroup | undefined = this.findMappedGroup(document.groups, parentGroup.uuid.id)
    if (mappedParent === undefined) {
      throw new Error('保险库分组映射不存在')
    }
    const mapped: VaultGroup = mapGroup(created, kdbx.meta.customIcons, mappedParent.path)
    mappedParent.groups.push(mapped)
    return mapped
  }

  // 按 KDBX 语义，kdbx.remove 把整棵子树（子分组与条目）移入回收站，回收站关闭时彻底移除；
  // 映射树整块摘除该子树，只承载应用可见分组。
  removeGroup(document: VaultDocument, groupUuid: string): void {
    this.requireWritable(document)
    const kdbx: Kdbx = this.getKdbx(document)
    const group: KdbxGroup | undefined = kdbx.getGroup(groupUuid)
    if (group === undefined) {
      throw new Error('保险库分组不存在')
    }
    if (kdbx.getDefaultGroup().uuid.id === groupUuid) {
      throw new Error('根分组不能删除')
    }
    kdbx.remove(group)
    if (!this.removeMappedGroup(document.groups, groupUuid)) {
      throw new Error('保险库分组映射不存在')
    }
  }

  renameGroup(document: VaultDocument, groupUuid: string, name: string): VaultGroup {
    this.requireWritable(document)
    const kdbx: Kdbx = this.getKdbx(document)
    const group: KdbxGroup | undefined = kdbx.getGroup(groupUuid)
    if (group === undefined) {
      throw new Error('保险库分组不存在')
    }
    const mapped: VaultGroup | undefined = this.findMappedGroup(document.groups, groupUuid)
    if (mapped === undefined) {
      throw new Error('保险库分组映射不存在')
    }
    const parentPath: string | undefined = this.findMappedParentPath(document.groups, groupUuid, '')
    if (parentPath === undefined) {
      throw new Error('保险库分组映射不存在')
    }
    group.name = name
    group.times.update()
    mapped.name = name
    this.rewriteMappedPaths(mapped, parentPath)
    return mapped
  }

  loadEntryAvatar(document: VaultDocument, entryUuid: string): ArrayBuffer | undefined {
    const kdbx: Kdbx = this.getKdbx(document)
    const entry: KdbxEntry | undefined = this.findEntry(kdbx.groups, entryUuid)
    if (entry === undefined) {
      throw new Error('保险库条目不存在')
    }
    if (entry.customIcon === undefined) {
      return undefined
    }
    return kdbx.meta.customIcons.get(entry.customIcon.id)?.data
  }

  setEntryFavorite(document: VaultDocument, entryUuid: string, favorite: boolean): VaultEntry {
    return this.setEntryFlag(document, entryUuid, FAVORITE_KEY, favorite)
  }

  setEntryArchived(document: VaultDocument, entryUuid: string, archived: boolean): VaultEntry {
    return this.setEntryFlag(document, entryUuid, ARCHIVED_KEY, archived)
  }

  setEntryField(document: VaultDocument, entryUuid: string, name: string, value: string,
    protectedValue: boolean = false): void {
    this.requireWritable(document)
    const entry: KdbxEntry | undefined = this.findEntry(this.getKdbx(document).groups, entryUuid)
    if (entry === undefined) {
      throw new Error('保险库条目不存在')
    }
    entry.setField(name, value, protectedValue)
  }

  removeEntryField(document: VaultDocument, entryUuid: string, name: string): void {
    this.requireWritable(document)
    const entry: KdbxEntry | undefined = this.findEntry(this.getKdbx(document).groups, entryUuid)
    if (entry === undefined) {
      throw new Error('保险库条目不存在')
    }
    entry.fields.delete(name)
  }

  loadAttachment(document: VaultDocument, entryUuid: string, name: string): ArrayBuffer {
    const entry: KdbxEntry | undefined = this.findEntry(this.getKdbx(document).groups, entryUuid)
    if (entry === undefined) {
      throw new Error('保险库条目不存在')
    }
    const binary: KdbxBinary | KdbxBinaryWithHash | undefined = entry.binaries.get(name)
    if (binary === undefined) {
      throw new Error('保险库附件不存在')
    }
    const data: ProtectedValue | ArrayBuffer = attachmentData(binary)
    return data instanceof ProtectedValue ? data.getBinary().buffer as ArrayBuffer : (data as ArrayBuffer).slice(0)
  }

  // 二进制必须先进入库内池：kdbxweb 写出时按内容哈希在池里找引用，池外二进制会被整批跳过。
  async addAttachment(document: VaultDocument, entryUuid: string, name: string,
    data: ArrayBuffer): Promise<VaultAttachmentMeta> {
    this.requireWritable(document)
    const kdbx: Kdbx = this.getKdbx(document)
    const entry: KdbxEntry | undefined = this.findEntry(kdbx.groups, entryUuid)
    if (entry === undefined) {
      throw new Error('保险库条目不存在')
    }
    const uniqueName: string = uniqueAttachmentName(entry, name)
    const binary: KdbxBinaryWithHash = await kdbx.createBinary(data)
    entry.binaries.set(uniqueName, binary)
    entry.times.update()
    this.refreshMappedEntry(document, entry)
    return { name: uniqueName, size: attachmentSize(binary) }
  }

  removeAttachment(document: VaultDocument, entryUuid: string, name: string): void {
    this.requireWritable(document)
    const entry: KdbxEntry | undefined = this.findEntry(this.getKdbx(document).groups, entryUuid)
    if (entry === undefined) {
      throw new Error('保险库条目不存在')
    }
    if (!entry.binaries.has(name)) {
      throw new Error('保险库附件不存在')
    }
    entry.binaries.delete(name)
    entry.times.update()
    this.refreshMappedEntry(document, entry)
  }

  async write(document: VaultDocument): Promise<ArrayBuffer> {
    this.requireWritable(document)
    const kdbx: Kdbx = this.getKdbx(document)
    this.removeUnreferencedBinaries(kdbx)
    return kdbx.save()
  }

  async validate(data: ArrayBuffer, credential: VaultCredential): Promise<VaultDocument> {
    return this.unlock(data, credential)
  }

  async upgrade(document: VaultDocument): Promise<ArrayBuffer> {
    const kdbx: Kdbx = this.getKdbx(document)
    kdbx.upgrade()
    const data: ArrayBuffer = await kdbx.save()
    document.format = VaultFormat.Kdbx4
    return data
  }

  async selfTest(password: string): Promise<void> {
    await this.selfTestRoundTrip(password)
    const keyFile: Uint8Array = await KdbxCredentials.createRandomKeyFile()
    try {
      await this.selfTestCombinedCredential(password, keyFile)
    } finally {
      keyFile.fill(0)
    }
  }

  private async selfTestRoundTrip(password: string): Promise<void> {
    const credentials: KdbxCredentials = new KdbxCredentials(ProtectedValue.fromString(password))
    await credentials.ready
    const kdbx: Kdbx = Kdbx.create(credentials, 'KeePassHomo 阶段 0')
    kdbx.createDefaultGroup()
    kdbx.createRecycleBin()
    const entry: KdbxEntry = kdbx.createEntry(kdbx.getDefaultGroup())
    entry.setField('Title', '兼容性验证')
    entry.setField('Password', '初始密码', true)
    entry.pushHistory()
    entry.setField('Password', '更新密码', true)
    const attachment = await kdbx.createBinary(new Uint8Array([75, 68, 66, 88]).buffer)
    entry.binaries.set('validation.bin', attachment)
    const version4Data: ArrayBuffer = await kdbx.save()
    const version4: Kdbx = await Kdbx.load(version4Data, credentials)
    const loadedEntry: KdbxEntry = version4.getDefaultGroup().entries[0]
    if (!(loadedEntry.fields.get('Password') instanceof ProtectedValue)
      || loadedEntry.history.length !== 1 || loadedEntry.binaries.size !== 1
      || !version4.meta.recycleBinEnabled) {
      throw new Error('KDBX 4 兼容性自检失败')
    }
    version4.setVersion(3)
    const version3Data: ArrayBuffer = await version4.save()
    const version3Document: VaultDocument = await this.unlock(version3Data, { password })
    if (version3Document.format !== VaultFormat.Kdbx31) {
      throw new Error('KDBX 3.1 识别自检失败')
    }
    try {
      await this.write(version3Document)
      throw new Error('KDBX 3.1 只读约束自检失败')
    } catch (error) {
      if ((error as Error).message !== 'KDBX 3.1 以只读方式打开，请先升级到 KDBX 4') {
        throw error as Error
      }
    }
    const upgraded: Kdbx = await Kdbx.load(await this.upgrade(version3Document), credentials)
    if (upgraded.versionMajor !== 4) {
      throw new Error('KDBX 3.1 升级自检失败')
    }
    await this.requireInvalidCredential(version4Data)
    const invalidFile: ArrayBuffer = version4Data.slice(0)
    new DataView(invalidFile).setUint32(0, 0, true)
    await this.requireCategory(invalidFile, credentials, VaultEngineErrorCategory.InvalidFile)
    const unsupported: ArrayBuffer = version4Data.slice(0)
    new DataView(unsupported).setUint32(8, 0x00050000, true)
    await this.requireCategory(unsupported, credentials, VaultEngineErrorCategory.UnsupportedFormat)
    const corrupt: ArrayBuffer = version4Data.slice(0)
    const corruptBytes: Uint8Array = new Uint8Array(corrupt)
    const lastIndex: number = corruptBytes.length - 1
    corruptBytes[lastIndex] = corruptBytes[lastIndex] ^ 0x01
    await this.requireCategory(corrupt, credentials, VaultEngineErrorCategory.CorruptFile)
  }

  private async selfTestCombinedCredential(password: string, keyFile: Uint8Array): Promise<void> {
    const credentials: KdbxCredentials = new KdbxCredentials(
      ProtectedValue.fromString(password), keyFile)
    await credentials.ready
    const kdbx: Kdbx = Kdbx.create(credentials, 'KeePassHomo 组合凭据验证')
    const data: ArrayBuffer = await kdbx.save()
    const loaded: Kdbx = await Kdbx.load(data, credentials)
    if (loaded.meta.name !== 'KeePassHomo 组合凭据验证') {
      throw new Error('主密码与密钥文件组合凭据自检失败')
    }
  }

  private getKdbx(document: VaultDocument): Kdbx {
    const kdbx: Kdbx | undefined = this.documents.get(document)
    if (kdbx === undefined) {
      throw new Error('保险库文档不属于当前引擎')
    }
    return kdbx
  }

  private requireWritable(document: VaultDocument): void {
    if (document.format === VaultFormat.Kdbx31) {
      throw new Error('KDBX 3.1 以只读方式打开，请先升级到 KDBX 4')
    }
  }

  private hasKdbxSignature(data: ArrayBuffer): boolean {
    if (data.byteLength < 12) {
      return false
    }
    const view: DataView = new DataView(data)
    return view.getUint32(0, true) === KDBX_SIGNATURE_1
      && view.getUint32(4, true) === KDBX_SIGNATURE_2
  }

  private async requireInvalidCredential(data: ArrayBuffer): Promise<void> {
    const wrongCredentials: KdbxCredentials = new KdbxCredentials(
      ProtectedValue.fromString('KeePassHomo-invalid-credential'))
    await wrongCredentials.ready
    await this.requireCategory(data, wrongCredentials, VaultEngineErrorCategory.InvalidCredential)
  }

  private async requireCategory(data: ArrayBuffer, credentials: KdbxCredentials,
    category: VaultEngineErrorCategory): Promise<void> {
    try {
      const credential: VaultCredential = { password: 'unused' }
      if (category === VaultEngineErrorCategory.InvalidCredential
        || category === VaultEngineErrorCategory.CorruptFile) {
        await Kdbx.load(data, credentials)
      } else {
        await this.unlock(data, credential)
      }
    } catch (error) {
      if (category === VaultEngineErrorCategory.InvalidCredential
        || category === VaultEngineErrorCategory.CorruptFile) {
        const mapped: VaultEngineError = mapKdbxError(error as KdbxError)
        if (mapped.category === category) {
          return
        }
        throw new Error(`KDBX 错误分类自检失败：期望 ${category}，实际 ${mapped.category}`)
      }
      const actual: VaultEngineError = error as VaultEngineError
      if (actual.category === category) {
        return
      }
      throw new Error(`KDBX 错误分类自检失败：期望 ${category}，实际 ${actual.category ?? actual.message}`)
    }
    throw new Error(`KDBX 错误分类自检失败：期望 ${category}，实际未抛出错误`)
  }

  private findEntry(groups: KdbxGroup[], entryUuid: string): KdbxEntry | undefined {
    for (const group of groups) {
      for (const entry of group.entries) {
        if (entry.uuid.id === entryUuid) {
          return entry
        }
      }
      const childEntry: KdbxEntry | undefined = this.findEntry(group.groups, entryUuid)
      if (childEntry !== undefined) {
        return childEntry
      }
    }
    return undefined
  }

  // 写入 5 个保留字段与自定义字段；未列入 input.fields 的既有自定义字段会被删除。
  private writeFields(entry: KdbxEntry, input: VaultEntryInput): void {
    entry.setField('Title', input.title)
    entry.setField('UserName', input.username)
    entry.setField('Password', input.password, true)
    entry.setField('URL', input.url)
    entry.setField('Notes', input.notes)
    entry.tags = input.tags

    const incoming: Set<string> = new Set()
    for (const field of input.fields) {
      if (field.name.trim().length === 0) {
        throw new Error('自定义字段名不能为空')
      }
      entry.setField(field.name, field.value, field.protected)
      incoming.add(field.name)
    }

    const obsolete: string[] = []
    entry.fields.forEach((_field: string | ProtectedValue, name: string) => {
      if (RESERVED_FIELD_NAMES.includes(name) || incoming.has(name)) {
        return
      }
      obsolete.push(name)
    })
    for (const name of obsolete) {
      entry.fields.delete(name)
    }

    this.writeFieldTypes(entry, input.fields)
  }

  private writeFieldTypes(entry: KdbxEntry, fields: VaultFieldInput[]): void {
    const types: Record<string, string> = {}
    for (const field of fields) {
      if (field.type !== VaultFieldType.Text) {
        types[field.name] = field.type
      }
    }
    if (Object.keys(types).length === 0) {
      entry.customData?.delete(FIELD_TYPES_KEY)
      return
    }
    if (entry.customData === undefined) {
      entry.customData = new Map() as KdbxCustomDataMap
    }
    entry.customData.set(FIELD_TYPES_KEY, { value: JSON.stringify(types), lastModified: new Date() })
  }

  private writeLayoutType(entry: KdbxEntry, template: ItemTemplate | undefined): void {
    if (template === undefined) {
      return
    }
    if (entry.customData === undefined) {
      entry.customData = new Map() as KdbxCustomDataMap
    }
    entry.customData.set(LAYOUT_TYPE_KEY, { value: template, lastModified: new Date() })
  }

  // KDBX 自定义图标存于 meta 级共享图标池，条目仅通过 entry.customIcon 指向其中一项。
  private writeAvatar(entry: KdbxEntry, kdbx: Kdbx, avatar: ArrayBuffer | null | undefined): void {
    if (avatar === undefined) {
      return
    }
    if (avatar === null) {
      entry.customIcon = undefined
      entry.icon = 0
      return
    }
    entry.customIcon = this.customIconUuid(kdbx.meta.customIcons, avatar)
    entry.icon = CUSTOM_ICON_ID
  }

  private customIconUuid(customIcons: Map<string, KdbxCustomIcon>, data: ArrayBuffer): KdbxUuid {
    let existingId: string = ''
    customIcons.forEach((icon: KdbxCustomIcon, id: string) => {
      if (existingId.length === 0 && sameBytes(icon.data, data)) {
        existingId = id
      }
    })
    if (existingId.length > 0) {
      return new KdbxUuid(existingId)
    }
    const uuid: KdbxUuid = KdbxUuid.random()
    customIcons.set(uuid.id, { data })
    return uuid
  }

  // 附件增删后刷新映射树里的条目快照，调用方才能立刻看到最新附件列表。
  private refreshMappedEntry(document: VaultDocument, entry: KdbxEntry): void {
    const mapped: VaultEntry = mapEntry(entry, this.getKdbx(document).meta.customIcons)
    if (!this.replaceMappedEntry(document.groups, mapped)) {
      throw new Error('保险库条目映射不存在')
    }
  }

  // 只回收无人引用的附件二进制：不用 kdbx.cleanup，避免它顺带按 meta 配置裁剪历史记录。
  private removeUnreferencedBinaries(kdbx: Kdbx): void {
    const used: Set<string> = new Set()
    for (const group of kdbx.groups) {
      this.collectUsedBinaries(group, used)
    }
    for (const binary of kdbx.binaries.getAllWithHashes()) {
      if (!used.has(binary.hash)) {
        kdbx.binaries.deleteWithHash(binary.hash)
      }
    }
  }

  private collectUsedBinaries(group: KdbxGroup, used: Set<string>): void {
    for (const entry of group.entries) {
      this.collectEntryBinaries(entry, used)
      for (const historyEntry of entry.history) {
        this.collectEntryBinaries(historyEntry, used)
      }
    }
    for (const child of group.groups) {
      this.collectUsedBinaries(child, used)
    }
  }

  private collectEntryBinaries(entry: KdbxEntry, used: Set<string>): void {
    entry.binaries.forEach((binary: KdbxBinary | KdbxBinaryWithHash) => {
      if (KdbxBinaries.isKdbxBinaryWithHash(binary)) {
        used.add(binary.hash)
      }
    })
  }

  private setEntryFlag(document: VaultDocument, entryUuid: string, key: string, enabled: boolean): VaultEntry {
    this.requireWritable(document)
    const entry: KdbxEntry | undefined = this.findEntry(this.getKdbx(document).groups, entryUuid)
    if (entry === undefined) {
      throw new Error('保险库条目不存在')
    }
    entry.pushHistory()
    if (entry.customData === undefined) {
      entry.customData = new Map() as KdbxCustomDataMap
    }
    entry.customData.set(key, { value: enabled ? 'true' : 'false', lastModified: new Date() })
    entry.times.update()
    const mapped: VaultEntry = mapEntry(entry, this.getKdbx(document).meta.customIcons)
    if (!this.replaceMappedEntry(document.groups, mapped)) {
      throw new Error('保险库条目映射不存在')
    }
    return mapped
  }

  private removeMappedEntry(groups: VaultGroup[], entryUuid: string): boolean {
    for (const group of groups) {
      const index: number = group.entries.findIndex((entry: VaultEntry) => entry.uuid === entryUuid)
      if (index >= 0) {
        group.entries.splice(index, 1)
        return true
      }
      if (this.removeMappedEntry(group.groups, entryUuid)) {
        return true
      }
    }
    return false
  }

  private findMappedGroup(groups: VaultGroup[], groupUuid: string): VaultGroup | undefined {
    for (const group of groups) {
      if (group.uuid === groupUuid) {
        return group
      }
      const child: VaultGroup | undefined = this.findMappedGroup(group.groups, groupUuid)
      if (child !== undefined) {
        return child
      }
    }
    return undefined
  }

  private removeMappedGroup(groups: VaultGroup[], groupUuid: string): boolean {
    for (const group of groups) {
      const index: number = group.groups.findIndex((child: VaultGroup) => child.uuid === groupUuid)
      if (index >= 0) {
        group.groups.splice(index, 1)
        return true
      }
      if (this.removeMappedGroup(group.groups, groupUuid)) {
        return true
      }
    }
    return false
  }

  private findMappedParentPath(groups: VaultGroup[], groupUuid: string,
    parentPath: string): string | undefined {
    for (const group of groups) {
      if (group.uuid === groupUuid) {
        return parentPath
      }
      const found: string | undefined = this.findMappedParentPath(group.groups, groupUuid, group.path)
      if (found !== undefined) {
        return found
      }
    }
    return undefined
  }

  private rewriteMappedPaths(group: VaultGroup, parentPath: string): void {
    group.path = parentPath.length === 0 ? group.name : `${parentPath} / ${group.name}`
    for (const entry of group.entries) {
      entry.groupName = group.name
      entry.groupPath = group.path
    }
    for (const child of group.groups) {
      this.rewriteMappedPaths(child, group.path)
    }
  }

  private replaceMappedEntry(groups: VaultGroup[], replacement: VaultEntry): boolean {
    for (const group of groups) {
      const index: number = group.entries.findIndex((entry: VaultEntry) => entry.uuid === replacement.uuid)
      if (index >= 0) {
        group.entries[index] = replacement
        return true
      }
      if (this.replaceMappedEntry(group.groups, replacement)) {
        return true
      }
    }
    return false
  }
}

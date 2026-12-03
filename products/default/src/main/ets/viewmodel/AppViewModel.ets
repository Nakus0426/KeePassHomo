import { common, Want } from '@kit.AbilityKit'
import { BusinessError } from '@kit.BasicServicesKit'
import {
  AppErrorFactory,
  AppErrorModel,
  generateSshKeyPair,
  ItemTemplate,
  itemTemplateFrom,
  RESERVED_FIELD_NAMES,
  SshKeyAlgorithm,
  SshKeyPairText,
  VaultAuthMode,
  VaultEngineError,
  VaultEngineErrorCategory,
  VaultEntry,
  VaultEntryInput,
  VaultField,
  VaultFieldInput,
  VaultFieldType,
  VaultFormat,
  VaultGroup,
  VaultRepositoryError,
  VaultRepositoryErrorCategory,
  VaultSource,
} from '@ohos/common'
import { formatISO9075 } from '@wolfx/date-fns'
import { AppUtil, DateUtil, FileUtil, LogUtil, PreferencesUtil, ResUtil } from '@pura/harmony-utils'
import {
  ROUTE_CREATE_VAULT,
  ROUTE_FILE_SUMMARY,
  ROUTE_GENERATOR,
  ROUTE_UNLOCK,
  ROUTE_VAULT,
  ROUTE_WEBDAV,
  ROUTE_WELCOME,
} from '../constants/RouteConstants'
import {
  stageOneVaultStore,
  VaultAccess,
  VaultFileSummary,
  WebDavVaultTarget,
} from '../model/StageOneVaultStore'
import { UserCancelledError } from '../model/DocumentPicker'
import { appSessionState } from '../state/AppSessionState'
import { appRouter } from '../navigation/AppRouter'
import { WelcomeParam } from '../navigation/RouteParams'
import { EntryAttachmentEditor, EntryEditorViewModel, EntryFieldEditor } from './EntryEditorViewModel'
import { definitionFor, isTemplateFieldKey, ItemTemplateDefinition } from '../model/EntryTemplateCatalog'
import { vaultHomeViewModel } from './VaultHomeViewModel'
import { GeneratorViewModel } from './GeneratorViewModel'
import { VaultSessionViewModel } from './VaultSessionViewModel'

const ACTION_VIEW_DATA: string = 'ohos.want.action.viewData'
const ACTION_DIAL: string = 'ohos.want.action.dial'
const ACTION_SEND_TO_DATA: string = 'ohos.want.action.sendToData'

const TEMPLATE_PREFERENCES_NAME: string = 'entry_templates'
const RECENT_TEMPLATES_KEY: string = 'recent_templates'
// 品牌页最短展示时长（自品牌页首帧出现起算）。
const MIN_LAUNCH_VISIBLE_MS: number = 600
// 最近使用在模板选择器里置顶并带标记，最多 3 项。
const RECENT_TEMPLATE_LIMIT: number = 3
const EMPTY_TEMPLATES: string[] = []
// SSH 模板的字段名，与 EntryTemplateCatalog 的模板定义一致。
const SSH_KEY_NAME_ED25519: string = 'id_ed25519'
const SSH_KEY_NAME_RSA: string = 'id_rsa'

function sshKeyDefaultName(algorithm: SshKeyAlgorithm): string {
  return algorithm === SshKeyAlgorithm.Ed25519 ? SSH_KEY_NAME_ED25519 : SSH_KEY_NAME_RSA
}

function sshKeyAlgorithmLabel(algorithm: SshKeyAlgorithm): string {
  return algorithm === SshKeyAlgorithm.Ed25519 ? 'Ed25519' : 'RSA'
}

function sshKeyBits(algorithm: SshKeyAlgorithm): number {
  switch (algorithm) {
    case SshKeyAlgorithm.Rsa2048:
      return 2048
    case SshKeyAlgorithm.Rsa3072:
      return 3072
    case SshKeyAlgorithm.Rsa4096:
      return 4096
    default:
      return 256
  }
}

@ObservedV2
export class AppViewModel {
  @Trace busy: boolean = false
  @Trace status: string = ''
  @Trace lastError: AppErrorModel | undefined = undefined
  @Trace launchVisible: boolean = true
  @Trace shellVisible: boolean = false
  // 解锁分屏外移期间首页的进场进度：首页在解锁页之下，与两片外移并行缩放淡入。
  @Trace homeRevealProgress: number = 1
  @Trace fileSummary: VaultFileSummary | undefined = undefined
  @Trace unlockFailures: number = 0
  @Trace unlockBlocked: boolean = false
  @Trace revision: number = 0
  @Trace recentTemplates: ItemTemplate[] = []
  // 安全中心空态跳保险库新建：置位后由保险库首页消费一次。
  @Trace pendingNewEntry: boolean = false
  // 全局 EntrySheet 新建保存后的条目 uuid，供保险库首页做定位滚动。
  @Trace lastCreatedEntryUuid: string = ''
  readonly generator: GeneratorViewModel = new GeneratorViewModel()
  readonly session: VaultSessionViewModel = new VaultSessionViewModel()

  private launchTimer: number = -1
  private initialized: boolean = false
  private launchDwellElapsed: boolean = false
  private initialRoute: string = ''

  async initialize(context: common.UIAbilityContext): Promise<void> {
    this.setStatus('')
    this.launchVisible = true
    try {
      await stageOneVaultStore.initialize(context)
      this.refreshVault()
      // 路由等壳层挂载后再压栈：此时 Navigation 已具备承载页面的条件。
      this.initialRoute = stageOneVaultStore.hasRecentVault ? ROUTE_UNLOCK : ROUTE_WELCOME
    } catch (error) {
      this.reportBoundaryError('应用初始化失败，请重新启动应用', error)
    } finally {
      appSessionState.privacyCovered = false
      this.initialized = true
      this.mountShellIfSettled()
    }
  }

  // 品牌页首帧出现后由 LaunchPage 调用：展示时长不能把进程启动与首帧构建耗时算进去。
  startLaunchDwell(): void {
    clearTimeout(this.launchTimer)
    this.launchTimer = setTimeout(() => {
      this.launchDwellElapsed = true
      this.mountShellIfSettled()
    }, MIN_LAUNCH_VISIBLE_MS)
  }

  // AppShell 挂载后回话：品牌页退场时机由壳层决定，避免两层交接时露出空白帧。
  markShellReady(): void {
    if (this.initialRoute.length > 0) {
      appRouter.resetTo(this.initialRoute)
      this.initialRoute = ''
    }
    this.launchVisible = false
  }

  dispose(): void {
    clearTimeout(this.launchTimer)
    this.session.dispose()
  }

  private mountShellIfSettled(): void {
    if (this.initialized && this.launchDwellElapsed) {
      this.shellVisible = true
    }
  }

  switchModule(route: string): void {
    if (appSessionState.currentModule === route && appRouter.isHomePage()) {
      return
    }
    vaultHomeViewModel.showChrome()
    if (appSessionState.currentModule === ROUTE_GENERATOR) {
      this.generator.clearSensitiveState()
    }
    if (route !== ROUTE_VAULT && vaultHomeViewModel.batchMode) {
      vaultHomeViewModel.exitBatch()
    }
    appSessionState.setCurrentModule(route)
    if (route === ROUTE_GENERATOR) {
      this.generator.regenerate()
    }
    this.recordActivity()
  }

  // 安全中心空态：切到保险库并请求打开模板选择。
  requestNewEntry(): void {
    this.switchModule(ROUTE_VAULT)
    this.pendingNewEntry = true
  }

  consumeNewEntryRequest(): boolean {
    if (!this.pendingNewEntry) {
      return false
    }
    this.pendingNewEntry = false
    return true
  }

  markEntryCreated(entryUuid: string): void {
    this.lastCreatedEntryUuid = entryUuid
  }

  consumeCreatedEntry(): string {
    const entryUuid: string = this.lastCreatedEntryUuid
    this.lastCreatedEntryUuid = ''
    return entryUuid
  }

  async chooseLocalVault(): Promise<void> {
    this.busy = true
    try {
      this.fileSummary = await stageOneVaultStore.chooseLocalVault()
      this.refreshVault()
      // 已在摘要页（重选文件场景）不重复入栈，fileSummary 更新即刷新当前页
      const pathNames: Array<string> = appRouter.stack.getAllPathName()
      const stackTop: string | undefined = pathNames[pathNames.length - 1]
      if (stackTop !== ROUTE_FILE_SUMMARY) {
        appRouter.push(ROUTE_FILE_SUMMARY)
      }
      this.setStatus('')
    } catch (error) {
      if (error instanceof UserCancelledError) {
        this.setStatus('')
        return
      }
      this.reportBoundaryError(ResUtil.getStringSync($r('app.string.op_error_open_local')), error)
    } finally {
      this.busy = false
    }
  }

  // 重试沿用上次探明的来源，不再拉起系统选择器。
  async retryOpenVault(): Promise<void> {
    this.busy = true
    try {
      this.fileSummary = await stageOneVaultStore.retryFailedSource()
      this.refreshVault()
      this.setStatus('')
    } catch (error) {
      this.reportBoundaryError(ResUtil.getStringSync($r('app.string.op_error_open_local')), error)
    } finally {
      this.busy = false
    }
  }

  async chooseKeyFile(): Promise<void> {
    await this.bindKeyFile('选择密钥文件失败', async (): Promise<void> => {
      await stageOneVaultStore.chooseKeyFile()
    })
  }

  // 生成密钥文件同样拉起保存选择器：取消保存不改变既有绑定。
  async generateKeyFile(fileName: string): Promise<void> {
    await this.bindKeyFile(ResUtil.getStringSync($r('app.string.op_error_generate_keyfile')), async (): Promise<void> => {
      await stageOneVaultStore.generateKeyFile(fileName)
    })
  }

  private async bindKeyFile(operation: string, action: () => Promise<void>): Promise<void> {
    try {
      await action()
      this.refreshVault()
      this.setStatus('')
    } catch (error) {
      if (error instanceof UserCancelledError) {
        this.setStatus('')
        return
      }
      this.reportBoundaryError(operation, error)
    }
  }

  openCreateVault(): void {
    stageOneVaultStore.clearKeyFile()
    this.refreshVault()
    appRouter.push(ROUTE_CREATE_VAULT)
    this.setStatus('')
  }

  // NEW_INSTANCE 才会执行 push 动效；同帧清栈会被折叠成栈变浅，系统按移除页面播出反向动画。
  openUnlock(): void {
    appRouter.push(ROUTE_UNLOCK, undefined, { launchMode: LaunchMode.NEW_INSTANCE, animated: true })
    this.setStatus('')
  }

  openWebDav(): void {
    appRouter.push(ROUTE_WEBDAV)
    this.setStatus('')
  }

  // 远端解锁：先登记远端来源与仓储（不下载），再进入通用解锁页；解锁由解锁页的 unlockVault 统一完成。
  openWebDavUnlock(target: WebDavVaultTarget): void {
    stageOneVaultStore.prepareWebDavTarget(target)
    this.refreshVault()
    this.openUnlock()
  }

  clearKeyFile(): void {
    stageOneVaultStore.clearKeyFile()
    this.refreshVault()
  }

  chooseAnotherVault(): void {
    const param: WelcomeParam = { showBack: true }
    appRouter.push(ROUTE_WELCOME, param)
    this.setStatus('')
  }

  async createVault(vaultName: string, masterPassword: string, authMode: VaultAuthMode): Promise<void> {
    this.busy = true
    try {
      await stageOneVaultStore.createVault(vaultName.trim(), masterPassword, authMode)
      this.refreshVault()
      this.session.markUnlocked()
      appSessionState.setCurrentModule(ROUTE_VAULT)
      appRouter.clearToHome()
      this.setStatus('')
    } catch (error) {
      if (error instanceof UserCancelledError) {
        this.setStatus('')
        return
      }
      this.reportBoundaryError('创建保险库失败', error)
    } finally {
      this.busy = false
    }
  }

  // 成功返回 true（解锁页播放离场动画后自行跳转首页），失败经 lastError 通告页面。
  // 仅密钥文件也能解锁：凭据是否为空由页面判断，这里不再按密码长度拦截。
  async unlockVault(password: string): Promise<boolean> {
    if (this.unlockBlocked) {
      return false
    }
    this.busy = true
    try {
      await stageOneVaultStore.unlock(password)
      this.unlockFailures = 0
      this.refreshVault()
      this.session.markUnlocked()
      appSessionState.setCurrentModule(ROUTE_VAULT)
      this.setStatus('')
      return true
    } catch (error) {
      LogUtil.error('保险库解锁失败')
      const repositoryError: VaultRepositoryError = error as VaultRepositoryError
      if (repositoryError.category === VaultRepositoryErrorCategory.NotFound ||
        repositoryError.category === VaultRepositoryErrorCategory.PermissionDenied) {
        this.reportBoundaryError('保险库解锁失败，请重试', error)
        return false
      }
      const engineError: VaultEngineError = error as VaultEngineError
      if (engineError.category === VaultEngineErrorCategory.InvalidCredential) {
        this.unlockFailures++
        this.reportBoundaryError('保险库解锁失败，请重试', error)
        this.applyUnlockDelay()
        return false
      }
      this.reportBoundaryError('保险库解锁失败，请重试', error)
      return false
    } finally {
      this.busy = false
    }
  }

  prepareGenerator(): void {
    this.generator.status = ''
    this.generator.regenerate()
    this.recordActivity()
  }

  async upgradeLegacyVault(): Promise<void> {
    this.busy = true
    try {
      const backupName: string = await stageOneVaultStore.backupAndUpgrade()
      this.fileSummary = {
        name: stageOneVaultStore.currentSource.displayName,
        format: VaultFormat.Kdbx4,
        size: this.fileSummary?.size ?? 0,
        modifiedAt: Date.now() / 1000,
        // 升级走 writeSafely 并校验通过，写权限已被证明。
        access: VaultAccess.ReadWrite,
      }
      this.refreshVault()
      this.setStatus(`升级成功，备份文件：${backupName}`)
      this.recordActivity()
    } catch (error) {
      if (error instanceof UserCancelledError) {
        this.setStatus('')
        return
      }
      this.reportBoundaryError('KDBX 3.1 升级失败', error)
    } finally {
      this.busy = false
    }
  }

  async saveAsLocalVault(): Promise<void> {
    this.busy = true
    try {
      this.fileSummary = await stageOneVaultStore.saveAsLocalVault()
      this.refreshVault()
      this.setStatus('')
    } catch (error) {
      if (error instanceof UserCancelledError) {
        this.setStatus('')
        return
      }
      this.reportBoundaryError(ResUtil.getStringSync($r('app.string.op_error_save_as')), error)
    } finally {
      this.busy = false
    }
  }

  loadNewEntry(editor: EntryEditorViewModel, template: ItemTemplate, groupUuid: string = ''): void {
    editor.reset()
    editor.template = template
    editor.setGroup(this.requireGroup(groupUuid.length > 0 ? groupUuid : stageOneVaultStore.defaultGroupUuid()))
    this.appendMissingTemplateFields(editor, template)
    editor.initialValue = editor.currentValue()
    this.recordActivity()
  }

  loadEntryForEdit(editor: EntryEditorViewModel, entryUuid: string): void {
    const entry: VaultEntry = stageOneVaultStore.entry(entryUuid)
    editor.reset()
    editor.entryUuid = entry.uuid
    // 未标记类型的条目（其他客户端创建）按通用模板编辑，保存时不回写类型。
    editor.template = entry.template ?? ItemTemplate.Login
    editor.title = entry.title
    editor.favorite = entry.favorite
    editor.setGroup(this.requireGroup(entry.groupUuid))
    editor.username = stageOneVaultStore.field(entry, 'UserName')
    editor.password = stageOneVaultStore.field(entry, 'Password')
    editor.url = stageOneVaultStore.field(entry, 'URL')
    editor.notes = stageOneVaultStore.field(entry, 'Notes')
    // 复制一份：entry.tags 是 KDBX 内存模型的数组，直接改会让取消编辑也生效。
    editor.tags = entry.tags.slice()
    editor.fields = entry.fields
      .filter((field: VaultField) => !RESERVED_FIELD_NAMES.includes(field.name))
      .map((field: VaultField): EntryFieldEditor => {
        const edited: EntryFieldEditor = new EntryFieldEditor(isTemplateFieldKey(editor.template, field.name)
          ? field.name : '')
        edited.name = field.name
        edited.value = field.value
        edited.type = field.type
        edited.protected = field.protected
        return edited
      })
    this.appendMissingTemplateFields(editor, editor.template)
    editor.syncAttachments(entry.attachments)
    editor.loadSshKeys()
    editor.avatarData = stageOneVaultStore.loadEntryAvatar(entryUuid)
    editor.initialValue = editor.currentValue()
    this.recordActivity()
  }

  // SSH 密钥行的字段值是多条密钥的 JSON，空列表时不写入库，与模板字段空值规则一致。
  private appendMissingTemplateFields(editor: EntryEditorViewModel, template: ItemTemplate): void {
    const definition: ItemTemplateDefinition = definitionFor(template)
    for (const field of definition.fields) {
      if (field.reservedField.length > 0 || field.attachments || editor.templateField(field.key) !== undefined) {
        continue
      }
      editor.appendTemplateField(field.key, field.type, field.protected)
    }
  }

  // 只落盘并刷新派生数据；是否关闭编辑器由调用方决定。
  async saveEntry(editor: EntryEditorViewModel): Promise<boolean> {
    const fields: VaultFieldInput[] = editor.fieldInputs()
    const invalidFieldMessage: string = this.validateCustomFields(fields)
    if (invalidFieldMessage.length > 0) {
      this.setStatus(invalidFieldMessage)
      return false
    }
    this.busy = true
    const input: VaultEntryInput = {
      groupUuid: editor.groupUuid,
      title: editor.title.trim(),
      username: editor.username,
      password: editor.password,
      url: editor.url.trim(),
      notes: editor.notes,
      fields,
      tags: editor.tags,
      avatar: editor.avatarInput(),
      // 类型新建即固定：仅在创建时写入，更新不携带。
      template: editor.entryUuid.length === 0 ? editor.template : undefined,
    }
    try {
      const saved: VaultEntry = await stageOneVaultStore.saveEntry(editor.entryUuid, input,
        editor.attachmentChanges())
      // 采纳落盘后的条目标识：同一次编辑会话内再次保存走更新，不会重复创建条目。
      editor.entryUuid = saved.uuid
      // 收藏不是 KDBX 字段，由引擎单独写入；新建条目只能在拿到 uuid 后补写。
      if (saved.favorite !== editor.favorite) {
        await stageOneVaultStore.setFavorite(saved.uuid, editor.favorite)
      }
      // 附件名可能被引擎去重改名，按落盘结果重建草稿。
      editor.syncAttachments(saved.attachments)
      editor.markSaved()
      // 首页快照由 EntrySheet 在半模态收起后重建：列表变更放在动画上下文里才可见。
      this.revision++
      this.setStatus('')
      this.recordActivity()
      return true
    } catch (error) {
      this.reportBoundaryError('保存条目失败', error)
      return false
    } finally {
      this.busy = false
    }
  }

  // 最近使用是界面偏好，非敏感；读取失败按空处理不影响新建流程。
  loadRecentTemplates(): void {
    const stored: string[] = PreferencesUtil.getSync(
      RECENT_TEMPLATES_KEY, EMPTY_TEMPLATES, TEMPLATE_PREFERENCES_NAME) as string[]
    this.recentTemplates = stored
      .map((value: string) => itemTemplateFrom(value))
      .filter((template: ItemTemplate | undefined) => template !== undefined) as ItemTemplate[]
  }

  markTemplateUsed(template: ItemTemplate): void {
    if (this.recentTemplates[0] === template) {
      return
    }
    const next: ItemTemplate[] = [template]
    for (const used of this.recentTemplates) {
      if (used !== template && next.length < RECENT_TEMPLATE_LIMIT) {
        next.push(used)
      }
    }
    this.recentTemplates = next
    // 异步落盘：调用点在新建半模态交接路径上，不能阻塞首帧。
    PreferencesUtil.put(RECENT_TEMPLATES_KEY, next, TEMPLATE_PREFERENCES_NAME)
      .catch((error: BusinessError) => {
        LogUtil.error(`最近使用模板写入失败，错误码=${error.code}`)
      })
  }

  // 附件字节按需读取：只在导出时调用，列表不持有内容。
  readAttachment(entryUuid: string, name: string): ArrayBuffer {
    return stageOneVaultStore.loadAttachment(entryUuid, name)
  }

  // 生成结果作为一条新密钥草稿加进条目，名称按算法取默认名并自动去重。
  async generateSshKeyPair(editor: EntryEditorViewModel, algorithm: SshKeyAlgorithm): Promise<boolean> {
    if (this.busy) {
      return false
    }
    this.busy = true
    try {
      const pair: SshKeyPairText = await generateSshKeyPair(algorithm)
      editor.addSshKey(sshKeyDefaultName(algorithm), pair.privateKey, pair.publicKey,
        sshKeyAlgorithmLabel(algorithm), sshKeyBits(algorithm))
      this.setStatus('')
      this.recordActivity()
      return true
    } catch (error) {
      this.reportBoundaryError('生成 SSH 密钥失败', error)
      return false
    } finally {
      this.busy = false
    }
  }

  // 字段名不能为空，也不能与保留字段名冲突，否则会覆盖固定字段。
  private validateCustomFields(fields: VaultFieldInput[]): string {
    for (const field of fields) {
      const name: string = field.name.trim()
      if (name.length === 0) {
        return '自定义字段名不能为空'
      }
      if (RESERVED_FIELD_NAMES.includes(name)) {
        return `自定义字段名不能使用固定字段名：${name}`
      }
    }
    return ''
  }

  // 值缺少协议前缀时补齐，否则系统无法解析目标。
  openFieldAction(value: string, type: VaultFieldType): void {
    const trimmed: string = value.trim()
    if (trimmed.length === 0) {
      return
    }
    let action: string = ''
    let uri: string = ''
    if (type === VaultFieldType.Url) {
      action = ACTION_VIEW_DATA
      uri = /^[a-z][a-z0-9+.-]*:/i.test(trimmed) ? trimmed : `https://${trimmed}`
    } else if (type === VaultFieldType.Address) {
      action = ACTION_VIEW_DATA
      uri = `geo:0,0?q=${encodeURIComponent(trimmed)}`
    } else if (type === VaultFieldType.Phone) {
      action = ACTION_DIAL
      uri = `tel:${trimmed}`
    } else if (type === VaultFieldType.Email) {
      action = ACTION_SEND_TO_DATA
      uri = `mailto:${trimmed}`
    } else {
      return
    }
    const context: common.UIAbilityContext = AppUtil.getContext() as common.UIAbilityContext
    const want: Want = { action, uri }
    context.startAbility(want).catch((error: BusinessError) => {
      this.setStatus('未找到可处理该内容的应用')
      LogUtil.error(`外部动作打开失败，类型=${type}，错误码=${error.code}`)
    })
    this.recordActivity()
  }

  // 收藏是行内轻操作，不占用全局 busy：否则编辑面板的保存按钮会被连带置为保存中。
  async toggleFavorite(entryUuid: string): Promise<void> {
    try {
      const entry: VaultEntry = stageOneVaultStore.entry(entryUuid)
      await stageOneVaultStore.setFavorite(entry.uuid, !entry.favorite)
      this.refreshVault()
      this.setStatus('')
      this.recordActivity()
    } catch (error) {
      this.reportBoundaryError('更新收藏状态失败', error)
    }
  }

  // 复制为副本：沿用同一份草稿另存一条新条目，标题加后缀避免与源条目混淆。
  async duplicateEntry(entryUuid: string): Promise<string> {
    const editor: EntryEditorViewModel = new EntryEditorViewModel()
    try {
      this.loadEntryForEdit(editor, entryUuid)
      const attachments: EntryAttachmentEditor[] = editor.visibleAttachments()
      editor.syncAttachments([])
      for (const attachment of attachments) {
        editor.addAttachment(attachment.name, stageOneVaultStore.loadAttachment(entryUuid, attachment.name))
      }
    } catch (error) {
      this.reportBoundaryError('复制条目失败', error)
      return ''
    }
    editor.title = `${editor.title}${ResUtil.getStringSync($r('app.string.entry_copy_suffix'))}`
    // 副本按新建处理：清空 uuid 与新建才消费的模板类型；头像要重新标记为写入，否则保持原值不会落盘。
    editor.entryUuid = ''
    if (editor.avatarData !== undefined) {
      editor.setAvatar(editor.avatarData)
    }
    const saved: boolean = await this.saveEntry(editor)
    return saved ? editor.entryUuid : ''
  }

  async deleteEntry(entryUuid: string): Promise<boolean> {
    this.busy = true
    try {
      await stageOneVaultStore.deleteEntry(entryUuid)
      // 首页快照由调用方在动画上下文里重建：卡片出场与其余卡片上移才有转场动画。
      this.revision++
      this.setStatus('')
      this.recordActivity()
      return true
    } catch (error) {
      this.reportBoundaryError('删除条目失败', error)
      return false
    } finally {
      this.busy = false
    }
  }

  async deleteEntries(entryUuids: string[]): Promise<boolean> {
    this.busy = true
    try {
      await stageOneVaultStore.deleteEntries(entryUuids)
      this.revision++
      this.setStatus('')
      this.recordActivity()
      return true
    } catch (error) {
      this.reportBoundaryError('批量删除条目失败', error)
      return false
    } finally {
      this.busy = false
    }
  }

  async setArchivedMany(entryUuids: string[], archived: boolean): Promise<boolean> {
    this.busy = true
    try {
      await stageOneVaultStore.setArchivedMany(entryUuids, archived)
      this.revision++
      this.setStatus('')
      this.recordActivity()
      return true
    } catch (error) {
      this.reportBoundaryError(archived ? '批量归档条目失败' : '批量恢复条目失败', error)
      return false
    } finally {
      this.busy = false
    }
  }

  async createGroup(parentGroupUuid: string, name: string): Promise<boolean> {
    this.busy = true
    try {
      await stageOneVaultStore.createGroup(parentGroupUuid, name)
      this.revision++
      this.setStatus('')
      this.recordActivity()
      return true
    } catch (error) {
      this.reportBoundaryError('新建分组失败', error)
      return false
    } finally {
      this.busy = false
    }
  }

  // 分组下的条目随子树离开可见树，首页快照必须当场重建（条目删除由首页在动画上下文重建）。
  async deleteGroup(groupUuid: string): Promise<boolean> {
    this.busy = true
    try {
      await stageOneVaultStore.deleteGroup(groupUuid)
      // 首页分组筛选可能正指向被删分组：悬空 uuid 会让整张列表被判为无结果，先摘掉再重建快照。
      vaultHomeViewModel.dropGroupFilter(groupUuid)
      this.refreshVault()
      this.setStatus('')
      this.recordActivity()
      return true
    } catch (error) {
      this.reportBoundaryError('删除分组失败', error)
      return false
    } finally {
      this.busy = false
    }
  }

  // 分组名与路径变化不影响首页条目，故只推进 revision，不重建快照。
  async renameGroup(groupUuid: string, name: string): Promise<boolean> {
    this.busy = true
    try {
      await stageOneVaultStore.renameGroup(groupUuid, name)
      this.revision++
      this.setStatus('')
      this.recordActivity()
      return true
    } catch (error) {
      this.reportBoundaryError('重命名分组失败', error)
      return false
    } finally {
      this.busy = false
    }
  }

  // 归档改变条目归属分类，必须重建列表快照；半模态收起由调用方负责。
  async toggleArchived(entryUuid: string): Promise<boolean> {
    this.busy = true
    try {
      const entry: VaultEntry = stageOneVaultStore.entry(entryUuid)
      await stageOneVaultStore.setArchived(entry.uuid, !entry.archived)
      this.refreshVault()
      this.setStatus('')
      this.recordActivity()
      return true
    } catch (error) {
      this.reportBoundaryError('更新归档状态失败', error)
      return false
    } finally {
      this.busy = false
    }
  }

  async copyValue(value: string): Promise<boolean> {
    if (value.length === 0) {
      return false
    }
    try {
      await this.session.copyValue(value)
      return true
    } catch (error) {
      this.reportBoundaryError('复制失败', error)
      return false
    }
  }

  async lockVault(): Promise<void> {
    this.generator.clearSensitiveState()
    try {
      await this.session.lockVault()
    } catch (error) {
      this.reportBoundaryError('锁定时清除剪贴板失败', error)
    }
  }

  recordActivity(): void {
    this.session.recordActivity()
  }

  onVaultLockChanged(): void {
    if (appSessionState.vaultLocked && this.isUnlockedRoute()) {
      vaultHomeViewModel.clear()
      this.generator.clearSensitiveState()
      this.session.onVaultLocked()
      appRouter.lockToUnlock()
    }
  }

  onSensitiveEpochChanged(): void {
    this.generator.clearSensitiveState()
  }

  onForegroundEpochChanged(): void {
    const locked: boolean = this.session.onForeground()
    this.refreshVault()
    if (locked && this.isUnlockedRoute()) {
      appRouter.lockToUnlock()
    }
    appSessionState.privacyCovered = false
  }

  @Computed
  get clipboardSeconds(): number {
    return this.session.clipboardSeconds
  }

  formatSize(size: number): string {
    return FileUtil.getFormatFileSize(size, 1)
  }

  formatName(format: VaultFormat): string {
    return format === VaultFormat.Kdbx31 ? 'KDBX 3.1' : 'KDBX 4.x'
  }

  currentFormatLabel(): string {
    return this.formatName(this.currentFormat())
  }

  formatTime(time: number): string {
    return formatISO9075(new Date(time))
  }

  formatMinute(timeSeconds: number): string {
    return DateUtil.getFormatDateStr(timeSeconds * 1000, 'yyyy-MM-dd HH:mm')
  }

  currentModifiedAt(): number {
    this.revision
    return stageOneVaultStore.currentModifiedAt
  }

  hasRecentVault(): boolean {
    this.revision
    return stageOneVaultStore.hasRecentVault
  }

  currentSource(): VaultSource {
    this.revision
    return stageOneVaultStore.currentSource
  }

  // 无最近库也按不可写处理；所有页面与半模态统一读这一处能力。
  @Computed
  get readOnly(): boolean {
    return this.hasRecentVault() ? this.currentSource().readOnly : true
  }

  vaultDisplayName(): string {
    const raw: string = this.currentSource().displayName
    return raw.toLowerCase().endsWith('.kdbx') ? raw.slice(0, raw.length - 5) : raw
  }

  currentKeyFileName(): string {
    this.revision
    return stageOneVaultStore.currentKeyFileName
  }

  currentKeyFileUri(): string {
    this.revision
    return stageOneVaultStore.currentKeyFileUri
  }

  currentKeyFileFingerprint(): string {
    this.revision
    return stageOneVaultStore.currentKeyFileFingerprint
  }

  currentKeyFileSize(): number {
    this.revision
    return stageOneVaultStore.currentKeyFileSize
  }

  currentFormat(): VaultFormat {
    this.revision
    return stageOneVaultStore.currentFormat
  }

  isKdbx31(): boolean {
    return this.currentFormat() === VaultFormat.Kdbx31
  }

  groups(): VaultGroup[] {
    this.revision
    return stageOneVaultStore.groups()
  }

  topLevelGroups(): VaultGroup[] {
    this.revision
    return stageOneVaultStore.topLevelGroups()
  }

  // 根分组是 KDBX 文档容器组，groups() 首项必为根组；取不到即文档损坏。
  rootGroup(): VaultGroup {
    this.revision
    const groups: VaultGroup[] = stageOneVaultStore.groups()
    if (groups.length === 0) {
      throw new Error('保险库缺少默认分组')
    }
    return groups[0]
  }

  // 条目所在组必然存在于全量分组，取不到即数据损坏。
  requireGroup(groupUuid: string): VaultGroup {
    const group: VaultGroup | undefined = this.groups()
      .find((item: VaultGroup) => item.uuid === groupUuid)
    if (group === undefined) {
      throw new Error('保险库分组不存在')
    }
    return group
  }

  entry(entryUuid: string): VaultEntry {
    this.revision
    return stageOneVaultStore.entry(entryUuid)
  }

  field(entry: VaultEntry, key: string): string {
    this.revision
    return stageOneVaultStore.field(entry, key)
  }

  loadEntryAvatar(entryUuid: string): ArrayBuffer | undefined {
    this.revision
    return stageOneVaultStore.loadEntryAvatar(entryUuid)
  }

  private setStatus(message: string): void {
    this.status = message
    this.lastError = undefined
  }

  private applyUnlockDelay(): void {
    const delay: number = Math.min(this.unlockFailures, 5) * 1000
    this.unlockBlocked = true
    setTimeout(() => this.unlockBlocked = false, delay)
  }

  private isUnlockedRoute(): boolean {
    const route: string = appRouter.currentRouteName()
    return route !== ROUTE_WELCOME && route !== ROUTE_CREATE_VAULT && route !== ROUTE_FILE_SUMMARY &&
      route !== ROUTE_UNLOCK
  }

  private refreshVault(): void {
    this.revision++
    this.refreshHomeSnapshot()
  }

  // 只重建首页快照，不推进 revision。刷新时机由调用方决定：
  // 首页在动画上下文调用，让列表增删、重排在可见时播出转场。
  refreshHomeSnapshot(): void {
    vaultHomeViewModel.invalidate()
  }

  private reportBoundaryError(operation: string, error: Object): void {
    const appError: AppErrorModel = AppErrorFactory.from(error, operation)
    this.lastError = appError
    this.status = appError.message
    LogUtil.error(`${operation}，错误分类=${appError.category}，错误码=${appError.logCode}`)
  }
}

export const appViewModel: AppViewModel = new AppViewModel()

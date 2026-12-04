import {
  AUDIT_CATEGORY_ORDER,
  AuditCategorySummary,
  AuditFinding,
  AuditIssueType,
  AuditSeverity,
  LocalSecurityAuditService,
  SecurityAuditReport,
  VaultEntry,
} from '@ohos/common'
import { DateUtil, LogUtil, ResUtil } from '@pura/harmony-utils'
import { stageOneVaultStore } from '../model/StageOneVaultStore'
import { appSessionState } from '../state/AppSessionState'

export enum SecurityOverviewState {
  Normal = 'normal',
  NoRisk = 'no_risk',
  Failed = 'failed',
  Empty = 'empty',
}

// 概览分类行：名称、图标、计数文案与标签语气都由审计结果映射，UI 不重复判断。
export interface SecurityCategoryRow {
  type: AuditIssueType
  name: Resource
  icon: Resource
  countText: ResourceStr
  severity: AuditSeverity
  enabled: boolean
}

// 审计原始结果：一条 finding 一项风险，可能多条指向同一个条目。
export interface SecurityRiskFinding {
  id: string
  entryUuid: string
  type: AuditIssueType
  title: string
  evidence: string
  severity: AuditSeverity
  groupUuid: string
  lastModifiedAt: number
  hasAvatar: boolean
  // 重复密码 / 重复条目的同组其余条目；其余为空。
  relatedEntryUuids: string[]
}

// 风险列表一行对应一个条目：该条目在当前筛选下的全部风险合并进同一行。
export interface SecurityRiskRow {
  id: string
  entryUuid: string
  title: string
  // 最高优先级的一条证据；其余条数由 moreCount 表达。
  evidence: string
  moreCount: number
  severity: AuditSeverity
  groupUuid: string
  lastModifiedAt: number
  hasAvatar: boolean
}

// 风险详情中的受影响条目：详情行只渲染摘要，头像字节随模型下发。
export interface SecurityRiskAffectedRow {
  uuid: string
  title: string
  groupPath: string
  avatarData: ArrayBuffer | undefined
}

// 条目风险详情：由一个条目出发的全部风险与展示摘要，页面只读不推导。
export interface SecurityRiskDetail {
  title: string
  groupPath: string
  meta: string
  avatarData: ArrayBuffer | undefined
  url: string
  findings: SecurityRiskFinding[]
  affected: SecurityRiskAffectedRow[]
  // 受影响条目来自共用密码还是重复条目，决定说明文案。
  reusedAffected: boolean
  hasHttp: boolean
  resolved: boolean
}

// 详情页首帧占位：首次读取前渲染空壳，resolved 为 false 不会提前闪收尾态。
export const EMPTY_SECURITY_RISK_DETAIL: SecurityRiskDetail = {
  title: '',
  groupPath: '',
  meta: '',
  avatarData: undefined,
  url: '',
  findings: [],
  affected: [],
  reusedAffected: false,
  hasHttp: false,
  resolved: false,
}

// 风险列表排序：默认严重度优先，另有最近修改与标题；严重度仍逐行展示。
export enum RiskSortField {
  Severity = 'severity',
  LastModified = 'last_modified',
  Title = 'title',
}

export interface SecurityRiskFilters {
  severity: AuditSeverity | undefined
  type: AuditIssueType | undefined
  // 分组筛选命中该组及全部后代组；空数组表示不按分组筛选。
  groupUuids: string[]
}

const AUDIT: LocalSecurityAuditService = new LocalSecurityAuditService()

function severityRank(severity: AuditSeverity): number {
  switch (severity) {
    case AuditSeverity.Critical:
      return 0
    case AuditSeverity.Warning:
      return 1
    default:
      return 2
  }
}

function typeRank(type: AuditIssueType): number {
  return AUDIT_CATEGORY_ORDER.indexOf(type)
}

function compareRiskRows(left: SecurityRiskRow, right: SecurityRiskRow, sort: RiskSortField): number {
  switch (sort) {
    case RiskSortField.LastModified:
      return right.lastModifiedAt - left.lastModifiedAt || left.title.localeCompare(right.title)
    case RiskSortField.Title:
      return left.title.localeCompare(right.title)
    default:
      return severityRank(left.severity) - severityRank(right.severity) || left.title.localeCompare(right.title)
  }
}

// 合并行的证据优先级：先比严重度，同严重度按分类顺序取更靠前的一条。
function isHigherPriority(finding: SecurityRiskFinding, severity: AuditSeverity, type: AuditIssueType): boolean {
  const severityDelta: number = severityRank(finding.severity) - severityRank(severity)
  return severityDelta !== 0 ? severityDelta < 0 : typeRank(finding.type) < typeRank(type)
}

// 类型 → 名称：概览卡片与类型筛选菜单共用同一份映射。
export function issueTypeLabel(type: AuditIssueType): Resource {
  switch (type) {
    case AuditIssueType.Breached:
      return $r('app.string.security_category_breached')
    case AuditIssueType.WeakPassword:
      return $r('app.string.security_category_weak')
    case AuditIssueType.ReusedPassword:
      return $r('app.string.security_category_reused')
    case AuditIssueType.OldPassword:
      return $r('app.string.security_category_old')
    case AuditIssueType.ExpiredItem:
      return $r('app.string.security_category_expired')
    case AuditIssueType.DuplicateEntry:
      return $r('app.string.security_category_duplicate')
    case AuditIssueType.InsecureHttp:
      return $r('app.string.security_category_http')
    default:
      return $r('app.string.security_category_missing_totp')
  }
}

// 分类图标是双色 SVG：按分类自己的严重度取色，0 项与未检测用中性版本。
// 每个图标两套（语义色 / 中性），深浅主题各一份，见 tools/icon-migration/generate_security_icons.py。
// 概览分类卡与风险详情卡共用同一份映射。
export function issueTypeIcon(type: AuditIssueType, active: boolean): Resource {
  switch (type) {
    case AuditIssueType.Breached:
      return active ? $r('app.media.security_breach_critical') : $r('app.media.security_breach_neutral')
    case AuditIssueType.WeakPassword:
      return active ? $r('app.media.security_weak_warning') : $r('app.media.security_weak_neutral')
    case AuditIssueType.ReusedPassword:
      return active ? $r('app.media.security_reused_warning') : $r('app.media.security_reused_neutral')
    case AuditIssueType.OldPassword:
      return active ? $r('app.media.security_old_hint') : $r('app.media.security_old_neutral')
    case AuditIssueType.ExpiredItem:
      return active ? $r('app.media.security_expired_warning') : $r('app.media.security_expired_neutral')
    case AuditIssueType.DuplicateEntry:
      return active ? $r('app.media.security_duplicate_warning') : $r('app.media.security_duplicate_neutral')
    case AuditIssueType.InsecureHttp:
      return active ? $r('app.media.security_http_warning') : $r('app.media.security_http_neutral')
    default:
      return active ? $r('app.media.security_totp_hint') : $r('app.media.security_totp_neutral')
  }
}

@ObservedV2
export class SecurityViewModel {
  @Trace state: SecurityOverviewState = SecurityOverviewState.Empty
  @Trace score: number = 0
  @Trace scannedEntries: number = 0
  @Trace scannedAt: number = 0
  @Trace categories: SecurityCategoryRow[] = []
  @Trace findings: SecurityRiskFinding[] = []
  @Trace totalFindings: number = 0
  // 已审计的数据版本：多个常驻页面都监听 revision，同一版本只扫一次。
  private refreshedRevision: number = -1

  // 数据版本未变时直接复用上一次审计结果；revision 触发的刷新都走这里。
  refreshIfStale(revision: number): void {
    if (this.refreshedRevision === revision) {
      return
    }
    this.refreshedRevision = revision
    this.refresh()
  }

  // 每次进入安全中心或保险库数据变化后重扫；本地审计为毫秒级，不做持久化。
  refresh(): void {
    if (appSessionState.vaultLocked) {
      this.clear()
      return
    }
    const entries: VaultEntry[] = stageOneVaultStore.entries()
    this.scannedEntries = entries.length
    if (entries.length === 0) {
      this.state = SecurityOverviewState.Empty
      this.categories = []
      this.findings = []
      this.totalFindings = 0
      return
    }
    try {
      const report: SecurityAuditReport = AUDIT.audit(entries, Date.now())
      this.applyReport(report)
    } catch (error) {
      // 本地审计理论上不失败；一旦失败保留旧结果并置失败态，与设计稿一致。
      LogUtil.error(`安全检测失败，错误=${error}`)
      this.state = SecurityOverviewState.Failed
    }
  }

  private clear(): void {
    this.refreshedRevision = -1
    this.state = SecurityOverviewState.Empty
    this.score = 0
    this.scannedEntries = 0
    this.scannedAt = 0
    this.categories = []
    this.findings = []
    this.totalFindings = 0
  }

  private applyReport(report: SecurityAuditReport): void {
    this.score = report.score
    this.scannedAt = report.scannedAt
    this.scannedEntries = report.scannedEntries
    this.totalFindings = report.findings.length
    this.categories = report.categories.map((category: AuditCategorySummary): SecurityCategoryRow => {
      const active: boolean = category.available && category.count > 0
      return {
        type: category.type,
        name: issueTypeLabel(category.type),
        icon: issueTypeIcon(category.type, active),
        countText: this.countText(category),
        severity: category.severity,
        enabled: active,
      }
    })
    this.findings = report.findings.map((finding: AuditFinding): SecurityRiskFinding => {
      const entry: VaultEntry = stageOneVaultStore.entry(finding.entryUuid)
      return {
        id: finding.id,
        entryUuid: finding.entryUuid,
        type: finding.type,
        title: finding.entryTitle,
        evidence: finding.evidence,
        severity: finding.severity,
        groupUuid: entry.groupUuid,
        lastModifiedAt: entry.lastModifiedAt,
        hasAvatar: entry.hasAvatar,
        relatedEntryUuids: finding.relatedEntryUuids,
      }
    })
    this.state = report.findings.length === 0 ? SecurityOverviewState.NoRisk : SecurityOverviewState.Normal
  }

  // 风险详情：一次取出该条目的全部风险；调用方打开页面时读取一次即可。
  findingsForEntry(entryUuid: string): SecurityRiskFinding[] {
    return this.findings.filter((finding: SecurityRiskFinding) => finding.entryUuid === entryUuid)
  }

  // 条目风险详情：摘要、受影响条目与收尾态都在这里一次算好，页面不再自行推导。
  detailForEntry(entryUuid: string): SecurityRiskDetail {
    if (entryUuid.length === 0 || appSessionState.vaultLocked) {
      return EMPTY_SECURITY_RISK_DETAIL
    }
    const entry: VaultEntry = stageOneVaultStore.entry(entryUuid)
    const findings: SecurityRiskFinding[] = this.findingsForEntry(entryUuid)
    const related: Set<string> = new Set<string>()
    let reused: boolean = false
    let hasHttp: boolean = false
    for (const finding of findings) {
      if (finding.type === AuditIssueType.ReusedPassword) {
        reused = true
      }
      if (finding.type === AuditIssueType.InsecureHttp) {
        hasHttp = true
      }
      if (finding.type === AuditIssueType.ReusedPassword || finding.type === AuditIssueType.DuplicateEntry) {
        for (const uuid of finding.relatedEntryUuids) {
          related.add(uuid)
        }
      }
    }
    const affected: SecurityRiskAffectedRow[] = []
    related.forEach((uuid: string) => {
      const relatedEntry: VaultEntry = stageOneVaultStore.entry(uuid)
      affected.push({
        uuid: uuid,
        title: relatedEntry.title,
        groupPath: relatedEntry.groupPath,
        avatarData: stageOneVaultStore.loadEntryAvatar(uuid),
      })
    })
    return {
      title: entry.title.length > 0
        ? entry.title : ResUtil.getStringSync($r('app.string.security_unnamed_entry').id),
      groupPath: entry.groupPath,
      meta: entry.lastModifiedAt > 0
        ? ResUtil.getStringSync($r('app.string.entry_menu_last_modified').id,
          [DateUtil.getFormatDateStr(entry.lastModifiedAt, 'yyyy-MM-dd')])
        : '',
      avatarData: stageOneVaultStore.loadEntryAvatar(entryUuid),
      url: stageOneVaultStore.field(entry, 'URL'),
      findings: findings,
      affected: affected,
      reusedAffected: reused,
      hasHttp: hasHttp,
      resolved: findings.length === 0,
    }
  }

  private countText(category: AuditCategorySummary): ResourceStr {
    if (!category.available) {
      return $r('app.string.security_undetected')
    }
    if (category.type === AuditIssueType.DuplicateEntry) {
      return $r('app.string.security_summary_groups', category.count, category.entryCount)
    }
    return $r('app.string.security_summary_items', category.count, category.entryCount)
  }

  // 风险列表筛选：严重度、类型与分组叠加；预设类型从概览行带入。
  // 结果按条目合并：同一条目在当前筛选下只占一行，证据取优先级最高的一条，其余计入 moreCount。
  filteredFindings(filters: SecurityRiskFilters, sort: RiskSortField = RiskSortField.Severity): SecurityRiskRow[] {
    const groups: Set<string> = new Set(filters.groupUuids)
    const visible: SecurityRiskFinding[] = this.findings.filter((row: SecurityRiskFinding) => {
      if (filters.severity !== undefined && row.severity !== filters.severity) {
        return false
      }
      if (filters.type !== undefined && row.type !== filters.type) {
        return false
      }
      return groups.size === 0 || groups.has(row.groupUuid)
    })
    const rows: SecurityRiskRow[] = []
    const indexByEntry: Map<string, number> = new Map()
    // 每行当前证据对应的类型，用于同严重度时按分类顺序挑证据；不进入行模型，列表不展示类型。
    const topTypes: AuditIssueType[] = []
    for (const finding of visible) {
      const index: number | undefined = indexByEntry.get(finding.entryUuid)
      if (index === undefined) {
        indexByEntry.set(finding.entryUuid, rows.length)
        topTypes.push(finding.type)
        rows.push({
          id: finding.entryUuid,
          entryUuid: finding.entryUuid,
          title: finding.title,
          evidence: finding.evidence,
          moreCount: 0,
          severity: finding.severity,
          groupUuid: finding.groupUuid,
          lastModifiedAt: finding.lastModifiedAt,
          hasAvatar: finding.hasAvatar,
        })
        continue
      }
      const row: SecurityRiskRow = rows[index]
      row.moreCount++
      if (isHigherPriority(finding, row.severity, topTypes[index])) {
        row.severity = finding.severity
        row.evidence = finding.evidence
        topTypes[index] = finding.type
      }
    }
    rows.sort((left: SecurityRiskRow, right: SecurityRiskRow): number => compareRiskRows(left, right, sort))
    return rows
  }
}

export const securityViewModel: SecurityViewModel = new SecurityViewModel()

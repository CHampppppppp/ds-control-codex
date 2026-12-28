// TASTE-517 · 关于和致谢, one layer in from 设置 › 通用 › 维护. A1's order: on top, ours — what DS Control is,
// under which copyright and licence (both still for the maintainer to confirm: the repository has no licence file of its
// own); below, every source we take from, one row each, grouped by what we took. A row is the name, then its address on one line with one
// small clipboard right after it, and under them whose it is, its licence and what we used (ACK-COPY: the shared
// `CopyButton`, no worded button and no status line). An address the repository does not record says so and has no
// clipboard. The App never opens these addresses (it works offline): they are only for copying.
import { CopyButton, Card, Hint, Row, Rows } from '../blocks'
import { t } from '../i18n'
import { creditGroups, credits, type Credit } from './credits'

function CreditRow({ credit }: { credit: Credit }) {
  const name = t.of('attribution.credit', `${credit.id}.name`)
  return <Row title={name} hint={t.of('attribution.credit', `${credit.id}.status`)}>
    {credit.address ? <CopyButton text={credit.address} show of={name} /> : <span>{t('about.address.unconfirmed.status')}</span>}
  </Row>
}

export function Attribution() {
  return <>
    <Card as="section" label={t('about.title')}>
      <Rows label={t('about.title')}>
        <Row title={t('about.copyright.label')}><span>{t('about.unconfirmed.status')}</span></Row>
        <Row title={t('about.license.label')}><span>{t('about.unconfirmed.status')}</span></Row>
        <Row title={t('about.licenses.label')}><span>{t('attribution.licenses.status')}</span></Row>
      </Rows>
    </Card>
    {creditGroups.map((group, index) => <Card key={group} as="section" title={t.of('about.group', `${group}.title`)}
      foot={index === creditGroups.length - 1 ? <Hint>{t('attribution.offline.status')}</Hint> : undefined}>
      <Rows label={t.of('about.group', `${group}.title`)}>
        {credits.filter(credit => credit.group === group).map(credit => <CreditRow key={credit.id} credit={credit} />)}
      </Rows>
    </Card>)}
  </>
}

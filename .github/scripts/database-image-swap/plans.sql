EXPLAIN (COSTS OFF) SELECT id, pdb.score(id) FROM organizations WHERE (name &&& 'kowal' OR nip &&& 'kowal') ORDER BY pdb.score(id) DESC LIMIT 40;
EXPLAIN (COSTS OFF) SELECT count(*) FROM counterparties WHERE organization_id = md5('org1')::uuid AND (full_name &&& 'nowak' OR surname &&& 'nowak');
EXPLAIN (COSTS OFF) SELECT id FROM organizations WHERE (name &&& 'trans' OR nip &&& 'trans') ORDER BY name, id LIMIT 20;

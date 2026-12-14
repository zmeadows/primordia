#[test]
fn calls_rds_smoke_check() {
    assert_eq!(primordia::rds::smoke_check(), "RDS module is reachable.");
}
